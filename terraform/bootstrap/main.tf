data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  buckets = {
    state   = "klab-tfstate-${local.account_id}"
    ansible = "klab-ansible-${local.account_id}"
  }
}