output "state_bucket" {
  description = "Bucket holding Terraform state files"
  value       = aws_s3_bucket.this["state"].bucket
}

output "ansible_bucket" {
  description = "Bucket Ansible uses for file transfer over Session Manager"
  value       = aws_s3_bucket.this["ansible"].bucket
}

output "node_instance_profile" {
  description = "Instance profile the cluster stack attaches to every node"
  value       = aws_iam_instance_profile.node.name
}

output "reaper_role_arn" {
  description = "Role the reaper schedule assumes to terminate klab-tagged instances"
  value       = aws_iam_role.reaper.arn
}

output "ci_plan_role_arn" {
  description = "Role GitHub Actions assumes to run terraform plan on pull requests"
  value       = aws_iam_role.ci_plan.arn
}