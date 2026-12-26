output "instance_ids" {
  description = "Instance ID per node key."
  value       = { for k, i in aws_instance.this : k => i.id }
}