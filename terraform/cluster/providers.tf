provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project   = "klab"
      Cluster   = var.cluster_name
      Stack     = "cluster"
      ManagedBy = "terraform"
    }
  }
}