output "control_plane_id" {
  description = "Instance ID of cp-1"
  value       = module.nodes.instance_ids["cp-1"]
}

output "node_ids" {
  description = "Instance ID per node."
  value       = module.nodes.instance_ids
}

output "ami_id" {
  description = "AMI the nodes booted from."
  value       = data.aws_ssm_parameter.ubuntu.insecure_value
}

output "expires_at" {
  description = "UTC time when the reaper terminates the nodes."
  value       = time_offset.expiry.rfc3339
}