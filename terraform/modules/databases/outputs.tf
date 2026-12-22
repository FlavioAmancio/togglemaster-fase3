output "rds_endpoints" {
  description = "Hostnames dos bancos RDS, indexados pela chave do mapa (auth-db, flag-db, targeting-db)."
  value       = { for k, v in aws_db_instance.this : k => nonsensitive(v.address) }
}

output "redis_endpoint" {
  description = "Hostname do no Redis."
  value       = aws_elasticache_cluster.this.cache_nodes[0].address
}

output "db_security_group_id" {
  description = "ID do security group compartilhado pelo RDS e pelo Redis."
  value       = aws_security_group.db.id
}
