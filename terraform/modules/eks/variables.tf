variable "project_name" {
  description = "Nome do projeto usado no prefixo e nas tags dos recursos."
  type        = string
}

variable "lab_role_arn" {
  description = "ARN da LabRole existente da AWS Academy."
  type        = string
}

variable "public_subnet_ids" {
  description = "IDs das subnets publicas onde os nos do EKS serao criados."
  type        = list(string)
}

variable "private_subnet_ids" {
  description = "IDs das subnets privadas vinculadas a VPC do cluster."
  type        = list(string)
}
