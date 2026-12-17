variable "resource_prefix" { type = string }
variable "vpc_id" { type = string }
variable "public_subnet_ids" { type = list(string) }
variable "app_subnet_ids" { type = list(string) }
variable "alb_sg_id" { type = string }
variable "app_sg_id" { type = string }
variable "bucket_name" { type = string }

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
}

# --- ECR Repository (scan on push) ---
resource "aws_ecr_repository" "app" {
  name                 = "${var.resource_prefix}-app"
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = { Name = "${var.resource_prefix}-ecr" }
}

# --- IAM Role & Instance Profile for k3s nodes ---
resource "aws_iam_role" "k3s" {
  name = "${var.resource_prefix}-k3s-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "k3s_ssm" {
  role       = aws_iam_role.k3s.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "k3s_ecr" {
  role       = aws_iam_role.k3s.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

resource "aws_iam_role_policy" "k3s_app_access" {
  name = "${var.resource_prefix}-k3s-least-privilege"
  role = aws_iam_role.k3s.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["ssm:GetParameter", "ssm:GetParametersByPath", "ssm:PutParameter"]
        Resource = "arn:aws:ssm:*:*:parameter/${var.resource_prefix}/*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:ListBucket"]
        Resource = [
          "arn:aws:s3:::${var.bucket_name}",
          "arn:aws:s3:::${var.bucket_name}/*"
        ]
      }
    ]
  })
}

resource "aws_iam_instance_profile" "k3s" {
  name = "${var.resource_prefix}-k3s-profile"
  role = aws_iam_role.k3s.name
}

# --- Generate k3s cluster join token and store in SSM ---
resource "random_password" "k3s_token" {
  length  = 32
  special = false
}

resource "aws_ssm_parameter" "k3s_token" {
  name  = "/${var.resource_prefix}/K3S_TOKEN"
  type  = "SecureString"
  value = random_password.k3s_token.result
}

# --- k3s Server Node (AZ-a) ---
resource "aws_instance" "k3s_server" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.small"
  subnet_id              = var.app_subnet_ids[0]
  vpc_security_group_ids = [var.app_sg_id]
  iam_instance_profile   = aws_iam_instance_profile.k3s.name

  user_data = <<-EOF
    #!/bin/bash
    set -euo pipefail
    apt-get update -y
    apt-get install -y curl awscli

    REGION=$(curl -s http://169.254.169.254/latest/meta-data/placement/region)
    K3S_TOKEN=$(aws ssm get-parameter --name "/${var.resource_prefix}/K3S_TOKEN" --with-decryption --region "$REGION" --query "Parameter.Value" --output text)

    curl -sfL https://get.k3s.io | K3S_TOKEN="$K3S_TOKEN" sh -s - server \
      --write-kubeconfig-mode 644 \
      --node-label topology.kubernetes.io/zone=us-east-1a
  EOF

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
    encrypted   = true
  }

  tags = { Name = "${var.resource_prefix}-k3s-server" }
}

# --- Launch Template for k3s Agent Nodes (ASG across 2 AZs) ---
resource "aws_launch_template" "k3s_agent" {
  name_prefix   = "${var.resource_prefix}-k3s-agent-"
  image_id      = data.aws_ami.ubuntu.id
  instance_type = "t3.small"

  iam_instance_profile {
    name = aws_iam_instance_profile.k3s.name
  }

  vpc_security_group_ids = [var.app_sg_id]

  user_data = base64encode(<<-EOF
    #!/bin/bash
    set -euo pipefail
    apt-get update -y
    apt-get install -y curl awscli

    REGION=$(curl -s http://169.254.169.254/latest/meta-data/placement/region)
    AZ=$(curl -s http://169.254.169.254/latest/meta-data/placement/availability-zone)
    K3S_TOKEN=$(aws ssm get-parameter --name "/${var.resource_prefix}/K3S_TOKEN" --with-decryption --region "$REGION" --query "Parameter.Value" --output text)

    curl -sfL https://get.k3s.io | K3S_URL="https://${aws_instance.k3s_server.private_ip}:6443" \
      K3S_TOKEN="$K3S_TOKEN" sh -s - agent \
      --node-label "topology.kubernetes.io/zone=$AZ"
  EOF
  )

  block_device_mappings {
    device_name = "/dev/sda1"
    ebs {
      volume_size = 20
      volume_type = "gp3"
      encrypted   = true
    }
  }

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.resource_prefix}-k3s-agent" }
  }
}

# --- Auto Scaling Group (2 agents across 2 AZs) ---
resource "aws_autoscaling_group" "k3s_agents" {
  name                = "${var.resource_prefix}-k3s-agents-asg"
  min_size            = 2
  max_size            = 4
  desired_capacity    = 2
  vpc_zone_identifier = var.app_subnet_ids

  launch_template {
    id      = aws_launch_template.k3s_agent.id
    version = "$Latest"
  }

  target_group_arns = [aws_lb_target_group.app.arn]

  tag {
    key                 = "Name"
    value               = "${var.resource_prefix}-k3s-agent"
    propagate_at_launch = true
  }
}

# --- Application Load Balancer (public subnets, 2 AZs) ---
resource "aws_lb" "app" {
  name               = "${var.resource_prefix}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [var.alb_sg_id]
  subnets            = var.public_subnet_ids

  tags = { Name = "${var.resource_prefix}-alb" }
}

resource "aws_lb_target_group" "app" {
  name     = "${var.resource_prefix}-tg"
  port     = 30080
  protocol = "HTTP"
  vpc_id   = var.vpc_id

  health_check {
    path                = "/readyz"
    protocol            = "HTTP"
    port                = "30080"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    matcher             = "200"
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app.arn
  }
}

output "ecr_repository_url" { value = aws_ecr_repository.app.repository_url }
output "alb_dns_name"       { value = aws_lb.app.dns_name }
output "k3s_server_id"      { value = aws_instance.k3s_server.id }
output "k3s_server_ip"      { value = aws_instance.k3s_server.private_ip }