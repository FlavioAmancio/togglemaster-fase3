terraform {
  backend "s3" {
    bucket       = "togglemaster-tfstate-395498503661"
    key          = "prod/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
}
