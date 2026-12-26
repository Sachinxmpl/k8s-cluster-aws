# Firewall

locals {
  roles = toset(["control_plane", "worker"])

  # open between every nodes 
  mesh = {
    bgp     = { protocol = "tcp", port = 179 }
    typha   = { protocol = "tcp", port = 5473 }
    ipip    = { protocol = "4", port = -1 }
    kubelet = { protocol = "tcp", port = 10250 }
  }

  # Every (rule, from_role, to_role) combination 
  mesh_rules = {
    for combo in setproduct(keys(local.mesh), local.roles, local.roles) :
    "${combo[0]}: ${combo[1]} to ${combo[2]}" => {
      protocol = local.mesh[combo[0]].protocol
      port     = local.mesh[combo[0]].port
      from     = combo[1]
      to       = combo[2]
    }
  }

  rules = merge(local.mesh_rules, {
    "api: worker to control_plane" = {
      protocol = "tcp", port = 6443, from = "worker", to = "control_plane"
    }
  })
}

resource "aws_security_group" "node" {
  for_each = local.roles

  name        = "${var.name}-${each.key}"
  description = "klab ${each.key} nodes"
  vpc_id      = aws_vpc.this.id

  tags = { Name = "${var.name}-${each.key}" }
}

resource "aws_vpc_security_group_ingress_rule" "node" {
  for_each = local.rules

  description                  = each.key
  security_group_id            = aws_security_group.node[each.value.to].id
  referenced_security_group_id = aws_security_group.node[each.value.from].id
  ip_protocol                  = each.value.protocol
  from_port                    = each.value.port
  to_port                      = each.value.port
}

resource "aws_vpc_security_group_egress_rule" "all" {
  for_each = aws_security_group.node

  description       = "all outbound: packages, images, SSM, AWS APIs"
  security_group_id = each.value.id
  ip_protocol       = "-1" # every protocol
  cidr_ipv4         = "0.0.0.0/0"
}