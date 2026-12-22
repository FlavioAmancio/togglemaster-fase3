output "vpc_id" {
  description = "ID da VPC do ToggleMaster."
  value       = module.network.vpc_id
}

output "public_subnet_ids" {
  description = "IDs das subnets publicas."
  value       = module.network.public_subnet_ids
}

output "private_subnet_ids" {
  description = "IDs das subnets privadas."
  value       = module.network.private_subnet_ids
}

output "ecr_repository_urls" {
  description = "URLs dos repositorios ECR, indexadas pelo nome do servico."
  value       = module.ecr.repository_urls
}

output "sqs_queue_url" {
  description = "URL da fila SQS de eventos."
  value       = module.async.sqs_queue_url
}

output "dynamodb_table_name" {
  description = "Nome da tabela DynamoDB de analytics."
  value       = module.async.dynamodb_table_name
}

output "rds_endpoints" {
  description = "Hostnames dos bancos RDS, indexados pela chave do mapa (auth-db, flag-db, targeting-db)."
  value       = module.databases.rds_endpoints
  sensitive   = false
}

output "redis_endpoint" {
  description = "Hostname do no Redis."
  value       = module.databases.redis_endpoint
}

output "eks_cluster_name" {
  description = "Nome do cluster EKS."
  value       = module.eks.cluster_name
}

output "eks_cluster_endpoint" {
  description = "Endpoint da API do cluster EKS."
  value       = module.eks.cluster_endpoint
}
