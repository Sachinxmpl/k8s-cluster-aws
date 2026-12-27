variable "cluster_name" {
  description = "Name of this cluster"
  type        = string
  default     = "klab"
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "ap-south-1"
}

variable "worker_count" {
  description = "Number of worker nodes"
  type        = number
  default     = 2

  validation {
    condition     = var.worker_count >= 1 && var.worker_count <= 5 && var.worker_count == floor(var.worker_count)
    error_message = "worker_count must be a whole number between 1 and 5."
  }
}

variable "instance_type" {
  description = "EC2 type for every node."
  type        = string

  # 2 vCPU, 8 GiB, on the Free plan list
  default = "m7i-flex.large"
}

variable "ubuntu_serial" {
  description = "Canonical Ubuntu 26.04 image serial. Bump it deliberately."
  type        = string
  default     = "20261218"
}

variable "ttl_hours" {
  description = "Hours after creation when the reaper terminates the nodes."
  type        = number
  default     = 4

  validation {
    condition     = var.ttl_hours >= 1 && var.ttl_hours <= 12 && var.ttl_hours == floor(var.ttl_hours)
    error_message = "ttl_hours must be a whole number between 1 and 12."
  }
}