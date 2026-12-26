resource "aws_instance" "this" {
  for_each = var.nodes

  ami                         = var.ami_id
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  vpc_security_group_ids      = [var.security_group_ids[each.value.role]]
  iam_instance_profile        = var.instance_profile
  associate_public_ip_address = true
  source_dest_check           = false

  user_data = templatefile("${path.module}/cloud-init.yaml.tftpl", {
    hostname = "${var.name}-${each.key}"
  })
  user_data_replace_on_change = true

  instance_initiated_shutdown_behavior = "terminate"

  metadata_options {
    // IMDSv2 only
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 30
    encrypted   = true
  }

  tags = {
    Name = "${var.name}-${each.key}"
    Role = each.value.role
  }
}