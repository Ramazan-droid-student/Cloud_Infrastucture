variable "resource_prefix" { type = string }
variable "db_subnet_ids" { type = list(string) }
variable "db_sg_id" { type = string }
variable "bucket_name" { type = string }
variable "backup_retention_days" { type = number }

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
}

# --- IAM Role & Instance Profile for DB VMs (SSM + S3 backups) ---
resource "aws_iam_role" "db" {
  name = "${var.resource_prefix}-db-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Action    = "sts:AssumeRole"
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.db.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "db_access" {
  name = "${var.resource_prefix}-db-least-privilege"
  role = aws_iam_role.db.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["ssm:GetParameter", "ssm:GetParametersByPath"]
        Resource = "arn:aws:ssm:*:*:parameter/${var.resource_prefix}/*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:GetObject", "s3:ListBucket"]
        Resource = [
          "arn:aws:s3:::${var.bucket_name}",
          "arn:aws:s3:::${var.bucket_name}/backups/*"
        ]
      }
    ]
  })
}

resource "aws_iam_instance_profile" "db" {
  name = "${var.resource_prefix}-db-profile"
  role = aws_iam_role.db.name
}

# --- MySQL Primary (AZ-a) ---
resource "aws_instance" "mysql_primary" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.small"
  subnet_id              = var.db_subnet_ids[0]
  vpc_security_group_ids = [var.db_sg_id]
  iam_instance_profile   = aws_iam_instance_profile.db.name

  user_data = <<-EOF
    #!/bin/bash
    set -euo pipefail
    apt-get update -y
    apt-get install -y mysql-server awscli jq

    # Configure MySQL for primary binlog replication
    cat <<MYSQL_CFG > /etc/mysql/mysql.conf.d/zz-replication.cnf
    [mysqld]
    bind-address = 0.0.0.0
    server-id = 1
    log_bin = /var/log/mysql/mysql-bin.log
    binlog_format = ROW
    MYSQL_CFG

    systemctl restart mysql
    systemctl enable mysql
  EOF

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
    encrypted   = true
  }

  tags = { Name = "${var.resource_prefix}-mysql-primary" }
}

# Separate encrypted EBS volume for MySQL data
resource "aws_ebs_volume" "mysql_data" {
  availability_zone = aws_instance.mysql_primary.availability_zone
  size              = 20
  type              = "gp3"
  encrypted         = true

  tags = {
    Name     = "${var.resource_prefix}-mysql-data"
    Snapshot = "true"
  }
}

resource "aws_volume_attachment" "mysql_data" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.mysql_data.id
  instance_id = aws_instance.mysql_primary.id
}

# --- MySQL Replica (AZ-b) ---
resource "aws_instance" "mysql_replica" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.small"
  subnet_id              = var.db_subnet_ids[1]
  vpc_security_group_ids = [var.db_sg_id]
  iam_instance_profile   = aws_iam_instance_profile.db.name

  user_data = <<-EOF
    #!/bin/bash
    set -euo pipefail
    apt-get update -y
    apt-get install -y mysql-server awscli jq

    cat <<MYSQL_CFG > /etc/mysql/mysql.conf.d/zz-replication.cnf
    [mysqld]
    bind-address = 0.0.0.0
    server-id = 2
    relay_log = /var/log/mysql/mysql-relay-bin.log
    read_only = 1
    MYSQL_CFG

    systemctl restart mysql
    systemctl enable mysql
  EOF

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
    encrypted   = true
  }

  tags = { Name = "${var.resource_prefix}-mysql-replica" }
}

# --- ClickHouse Analytics Node (AZ-a) ---
resource "aws_instance" "clickhouse" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = "t3.small"
  subnet_id              = var.db_subnet_ids[0]
  vpc_security_group_ids = [var.db_sg_id]
  iam_instance_profile   = aws_iam_instance_profile.db.name

  user_data = <<-EOF
    #!/bin/bash
    set -euo pipefail
    apt-get update -y
    apt-get install -y apt-transport-https ca-certificates curl gnupg
    curl -fsSL 'https://packages.clickhouse.com/rpm/lts/repodata/repomd.xml.key' | gpg --dearmor -o /usr/share/keyrings/clickhouse-keyring.gpg
    echo "deb [signed-by=/usr/share/keyrings/clickhouse-keyring.gpg] https://packages.clickhouse.com/deb stable main" > /etc/apt/sources.list.d/clickhouse.list
    apt-get update -y
    DEBIAN_FRONTEND=noninteractive apt-get install -y clickhouse-server clickhouse-client
    sed -i 's/<!-- <listen_host>::<\/listen_host> -->/<listen_host>0.0.0.0<\/listen_host>/' /etc/clickhouse-server/config.xml
    systemctl enable --now clickhouse-server
  EOF

  root_block_device {
    volume_size = 20
    volume_type = "gp3"
    encrypted   = true
  }

  tags = { Name = "${var.resource_prefix}-clickhouse" }
}

output "mysql_primary_private_ip" { value = aws_instance.mysql_primary.private_ip }
output "mysql_replica_private_ip" { value = aws_instance.mysql_replica.private_ip }
output "clickhouse_private_ip"    { value = aws_instance.clickhouse.private_ip }
output "db_instance_profile_name" { value = aws_iam_instance_profile.db.name }