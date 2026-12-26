locals {
  # cp-1 , w-1 ... w-N 
  nodes = merge(
    { "cp-1" = { role = "control_plane" } },
    { for i in range(var.worker_count) : "w-${i + 1}" => { role = "worker" } },
  )
}

// AMI Id for pinned serial, in this region
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/26.04/stable/${var.ubuntu_serial}/amd64/hvm/ebs-gp3/ami-id"
}


// Created by bootstrap module
data "aws_iam_instance_profile" "node" {
  name = "klab-node"
}

module "network" {
  source = "../modules/network"

  name              = var.cluster_name
  availability_zone = "${var.region}a"
}

module "nodes" {
  source = "../modules/nodes"

  name               = var.cluster_name
  nodes              = local.nodes
  ami_id             = data.aws_ssm_parameter.ubuntu.insecure_value
  instance_type      = var.instance_type
  subnet_id          = module.network.subnet_id
  security_group_ids = module.network.security_group_ids
  instance_profile   = data.aws_iam_instance_profile.node.name
}