module "network" {
  source          = "./modules/network"
  resource_prefix = var.resource_prefix
  vpc_cidr        = var.vpc_cidr
  azs             = var.azs
}

module "storage" {
  source                = "./modules/storage"
  resource_prefix       = var.resource_prefix
  backup_retention_days = var.backup_retention_days
}

module "security" {
  source              = "./modules/security"
  resource_prefix     = var.resource_prefix
  password_min_length = var.password_min_length
}
module "database" {
  source                = "./modules/database"
  resource_prefix       = var.resource_prefix
  db_subnet_ids         = module.network.db_subnet_ids
  db_sg_id              = module.network.db_sg_id
  bucket_name           = module.storage.bucket_name
  backup_retention_days = var.backup_retention_days
}
module "cluster" {
  source            = "./modules/cluster"
  resource_prefix   = var.resource_prefix
  vpc_id            = module.network.vpc_id
  public_subnet_ids = module.network.public_subnet_ids
  app_subnet_ids    = module.network.app_subnet_ids
  alb_sg_id         = module.network.alb_sg_id
  app_sg_id         = module.network.app_sg_id
  bucket_name       = module.storage.bucket_name
}