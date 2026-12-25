provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "klab"
      Stack     = "bootstrap"
      ManagedBy = "terraform"
    }
  }
}