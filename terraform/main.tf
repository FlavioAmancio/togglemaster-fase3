provider "aws" {
  region = var.region
}

module "network" {
  source = "./modules/network"

  project_name = var.project_name
}

module "ecr" {
  source = "./modules/ecr"
}

module "async" {
  source = "./modules/async"

  project_name = var.project_name
}

module "databases" {
  source = "./modules/databases"

  project_name       = var.project_name
  vpc_id             = module.network.vpc_id
  private_subnet_ids = module.network.private_subnet_ids
  db_password        = var.db_password
}

module "eks" {
  source = "./modules/eks"

  project_name       = var.project_name
  lab_role_arn       = data.aws_iam_role.lab_role.arn
  public_subnet_ids  = module.network.public_subnet_ids
  private_subnet_ids = module.network.private_subnet_ids
}
