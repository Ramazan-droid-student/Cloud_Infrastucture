variable "resource_prefix" { type = string }
variable "backup_retention_days" { type = number }

resource "aws_s3_bucket" "data" {
  bucket = "${var.resource_prefix}-storage-main"
  tags   = { Name = "${var.resource_prefix}-storage-main" }
}
resource "aws_s3_bucket_public_access_block" "data" {
  bucket                  = aws_s3_bucket.data.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "data" {
  bucket = aws_s3_bucket.data.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "data" {
  bucket = aws_s3_bucket.data.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "data" {
  bucket = aws_s3_bucket.data.id

  rule {
    id     = "expire-old-backups-and-versions"
    status = "Enabled"

    filter { prefix = "backups/" }

    expiration { days = var.backup_retention_days }
    noncurrent_version_expiration { noncurrent_days = var.backup_retention_days }
  }
}

output "bucket_name" { value = aws_s3_bucket.data.id }