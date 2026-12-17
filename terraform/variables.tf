variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "resource_prefix" {
  type = string
}

variable "app_name" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "azs" {
  type    = list(string)
  default = ["us-east-1a", "us-east-1b"]
}

variable "backup_retention_days" {
  type = number
}

variable "password_min_length" {
  type = number
}