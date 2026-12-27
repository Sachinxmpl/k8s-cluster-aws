# Event scheduler terminates nodes at a fixed time 

# Created by bootsrap stack 
data "aws_iam_role" "reaper" {
  name = "klab-reaper"
}

resource "time_offset" "expiry" {
  offset_hours = var.ttl_hours
  triggers = {
    instances = join(",", sort(values(module.nodes.instance_ids)))
  }
}

resource "aws_scheduler_schedule" "reaper" {
  name        = "${var.cluster_name}-reaper"
  description = "Terminate the ${var.cluster_name} nodes at their expiry"

  # One-time schedule. time_offset gives UTC, so say UTC explicitly.
  schedule_expression          = "at(${formatdate("YYYY-MM-DD'T'hh:mm:ss", time_offset.expiry.rfc3339)})"
  schedule_expression_timezone = "UTC"
  action_after_completion      = "DELETE" # remove the schedule once it has fired

  flexible_time_window {
    mode = "OFF"
  }

  # Universal target: Scheduler calls ec2:TerminateInstances itself. No Lambda.
  target {
    arn      = "arn:aws:scheduler:::aws-sdk:ec2:terminateInstances"
    role_arn = data.aws_iam_role.reaper.arn
    input    = jsonencode({ InstanceIds = values(module.nodes.instance_ids) })
  }
}