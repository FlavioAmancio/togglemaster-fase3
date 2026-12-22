output "vpc_id" {
  description = "ID da VPC."
  value       = aws_vpc.this.id
}

output "public_subnet_ids" {
  description = "IDs das subnets publicas (us-east-1a e us-east-1b)."
  value       = [for subnet in aws_subnet.public : subnet.id]
}

output "private_subnet_ids" {
  description = "IDs das subnets privadas (us-east-1a e us-east-1b)."
  value       = [for subnet in aws_subnet.private : subnet.id]
}
