terraform {
  # bucket, key and region are passed by 'make init'. Samecode can hold several clusters
  backend "s3" {
    use_lockfile = true
    encrypt      = true
  }
}
