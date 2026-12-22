output "repository_urls" {
  description = "URLs dos repositorios ECR, indexadas pelo nome do servico."
  value       = { for k, v in aws_ecr_repository.this : k => v.repository_url }
}
