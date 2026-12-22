output "sqs_queue_url" {
  description = "URL da fila SQS de eventos."
  value       = aws_sqs_queue.events.url
}

output "sqs_queue_arn" {
  description = "ARN da fila SQS de eventos."
  value       = aws_sqs_queue.events.arn
}

output "dynamodb_table_name" {
  description = "Nome da tabela DynamoDB de analytics."
  value       = aws_dynamodb_table.analytics.name
}
