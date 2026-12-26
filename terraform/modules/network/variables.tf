variable "name" {
  description = "Prefix for every resource name, e.g. klab."
  type        = string
}

variable "availability_zone" {
  description = "AZ for the subnet, e.g. ap-south-1a."
  type        = string
}

variable "vpc_cidr" {
  description = "VPC range."
  type        = string
  default     = "10.0.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0))
    error_message = "vpc_cidr must be a valid CIDR block."
  }
}

variable "subnet_cidr" {
  description = "Public subnet range, inside vpc_cidr."
  type        = string
  default     = "10.0.1.0/24"
}