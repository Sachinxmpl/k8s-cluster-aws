data "aws_iam_policy_document" "node_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"] # only EC2 instances
    }
  }
}

resource "aws_iam_role" "node" {
  name               = "klab-node"
  description        = "klab EC2 nodes: Session Manager only"
  assume_role_policy = data.aws_iam_policy_document.node_trust.json
}

resource "aws_iam_role_policy_attachment" "node_ssm" {
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "node" {
  name = "klab-node"
  role = aws_iam_role.node.name
}



data "aws_iam_policy_document" "reaper_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["scheduler.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "reaper" {
  name               = "klab-reaper"
  description        = "Terminates klab-tagged instances on a schedule"
  assume_role_policy = data.aws_iam_policy_document.reaper_trust.json
}

data "aws_iam_policy_document" "reaper" {
  statement {
    actions   = ["ec2:TerminateInstances"]
    resources = ["arn:aws:ec2:*:${local.account_id}:instance/*"]
    condition {
      test     = "StringEquals"
      variable = "aws:ResourceTag/Project"
      values   = ["klab"]
    }
  }
}

resource "aws_iam_role_policy" "reaper" {
  name   = "terminate-klab-instances"
  role   = aws_iam_role.reaper.id
  policy = data.aws_iam_policy_document.reaper.json
}