variable "name" {
  description = "Cluster name; prefixes every hostname, e.g. klab-cp-1."
  type        = string
}

variable "nodes" {
  description = "Nodes to create, keyed by short name: { \"cp-1\" = { role = \"control_plane\" } }."
  type        = map(object({ role = string }))

  validation {
    condition     = alltrue([for n in values(var.nodes) : contains(["control_plane", "worker"], n.role)])
    error_message = "Each node's role must be control_plane or worker."
  }
}

variable "ami_id" {
  description = "AMI every node boots from."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type for every node."
  type        = string
}

variable "subnet_id" {
  description = "Subnet the nodes are launched in."
  type        = string
}

variable "security_group_ids" {
  description = "Security group ID per role, from the network module."
  type        = map(string)
}

variable "instance_profile" {
  description = "Instance profile name the nodes run as (klab-node)."
  type        = string
}