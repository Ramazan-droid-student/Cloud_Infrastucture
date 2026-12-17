variable "resource_prefix" { type = string }
variable "password_min_length" { type = number }

resource "random_password" "secret_key" {
  length  = 48
  special = true
}

resource "random_password" "db_admin" {
  length           = var.password_min_length + 4
  special          = true
  override_special = "!#$%&*-_=+"
}

resource "random_password" "db_app_rw" {
  length           = var.password_min_length + 4
  special          = true
  override_special = "!#$%&*-_=+"
}

resource "random_password" "db_app_ro" {
  length           = var.password_min_length + 4
  special          = true
  override_special = "!#$%&*-_=+"
}

resource "aws_ssm_parameter" "secret_key" {
  name  = "/${var.resource_prefix}/SECRET_KEY"
  type  = "SecureString"
  value = random_password.secret_key.result
}

resource "aws_ssm_parameter" "db_admin" {
  name  = "/${var.resource_prefix}/DB_ADMIN_PASSWORD"
  type  = "SecureString"
  value = random_password.db_admin.result
}

resource "aws_ssm_parameter" "db_app_rw" {
  name  = "/${var.resource_prefix}/DB_APP_RW_PASSWORD"
  type  = "SecureString"
  value = random_password.db_app_rw.result
}

resource "aws_ssm_parameter" "db_app_ro" {
  name  = "/${var.resource_prefix}/DB_APP_RO_PASSWORD"
  type  = "SecureString"
  value = random_password.db_app_ro.result
}