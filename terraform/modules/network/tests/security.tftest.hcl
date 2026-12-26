mock_provider "aws" {} # fake AWS: no login, no cost

variables {
  name              = "test"
  availability_zone = "ap-south-1a"
}

run "no_ingress_from_the_internet" {
  command = plan

  assert {
    condition = alltrue([
      for rule in aws_vpc_security_group_ingress_rule.node :
      rule.cidr_ipv4 == null && rule.cidr_ipv6 == null
    ])
    error_message = "Ingress must reference a cluster security group, never a CIDR."
  }

  assert {
    condition     = contains(keys(aws_vpc_security_group_ingress_rule.node), "api: worker to control_plane")
    error_message = "Workers must be able to reach the API server on the control plane."
  }
}
