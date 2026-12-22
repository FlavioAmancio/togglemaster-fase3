variable "services" {
  description = "Nomes dos repositorios ECR, um por microsservico."
  type        = set(string)
  default = [
    "auth-service",
    "flag-service",
    "targeting-service",
    "evaluation-service",
    "analytics-service",
  ]
}
