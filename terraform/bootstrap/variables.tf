variable "region" {
  description = "AWS region for klab resource"
  type        = string
  default     = "ap-south-1"
}

variable "alert_email" {
  description = "Email address for sending alerts. Set with TF_VAR_alert_email environment variable"
  type        = string
  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.alert_email))
    error_message = "alert_email must be a valid email address."
  }
}

variable "monthly_budget_usd" {
  description = "Monthly spend, before credits, that the budget alerts against."
  type        = number
  default     = 25 # (140 usd free credit left )
}

variable "github_subject" {
  description = "OIDC subject prefix of the Github repo"
  type        = string
  default     = "repo:Sachinxmpl@161316552/k8s-cluster-aws@1505621637"
}