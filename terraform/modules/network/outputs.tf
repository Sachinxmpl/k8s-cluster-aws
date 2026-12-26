output "vpc_id" {
  description = "ID of the klab VPC."
  value       = aws_vpc.this.id
}

output "subnet_id" {
  description = "Public subnet the nodes are launched in."
  value       = aws_subnet.public.id
}

output "security_group_ids" {
  description = "Security group ID per role: { control_plane = ..., worker = ... }."
  value       = { for role, sg in aws_security_group.node : role => sg.id }
}