################################
# AWS S3
################################

data "aws_caller_identity" "my_account" {}

data "aws_iam_policy_document" "allow_cloudfront_access" {
  version = "2008-10-17"

  statement {
    sid    = "AllowCloudFrontServicePrincipal"
    effect = "Allow"

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    actions = ["s3:GetObject"]

    resources = ["${aws_s3_bucket.main_bucket.arn}/*"]

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = ["arn:aws:cloudfront::${data.aws_caller_identity.my_account.id}:distribution/${aws_cloudfront_distribution.main_cloudfront_distribution.id}"]
    }
  }
}

resource "aws_s3_bucket" "main_bucket" {
  bucket = "okjifoedjakljfdkla-s3-bucket"

  force_destroy = true

  tags = {
    Name = "main_bucket"
  }
}

resource "aws_s3_bucket_ownership_controls" "main_bucket_ownership_controls" {
  bucket = aws_s3_bucket.main_bucket.id

  rule {
    object_ownership = "BucketOwnerPreferred"
  }
}

resource "aws_s3_bucket_policy" "main_bucket_bucket_policy" {
  bucket = aws_s3_bucket.main_bucket.id
  policy = data.aws_iam_policy_document.allow_cloudfront_access.json
}

resource "aws_s3_object" "test_photo" {
  bucket       = aws_s3_bucket.main_bucket.id
  key          = "test.jpg"
  source       = "test.jpg"
  content_type = "jpg"
}

################################
# AWS CloudFront
################################

resource "aws_cloudfront_distribution" "main_cloudfront_distribution" {
  enabled = true

  origin {
    origin_id                = aws_s3_bucket.main_bucket.id
    domain_name              = aws_s3_bucket.main_bucket.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.main_bucket_oac.id
  }

  default_cache_behavior {
    allowed_methods  = ["GET", "HEAD"]
    cached_methods   = ["GET", "HEAD"]
    target_origin_id = aws_s3_bucket.main_bucket.id

    forwarded_values {
      query_string = false
      cookies {
        forward = "none"
      }
    }

    viewer_protocol_policy = "https-only"
    min_ttl                = 0
    default_ttl            = 86400
    max_ttl                = 31536000
  }

  restrictions {
    geo_restriction {
      restriction_type = "whitelist"
      locations        = ["JP"]
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate.main_acm_certificate.arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
    # cloudfront_default_certificate = true
  }

  aliases = ["images.example.com"]

  tags = {
    Name = "main-cloudfront-distribution"
  }
}

resource "aws_cloudfront_origin_access_control" "main_bucket_oac" {
  name = "main_bucket_oac"

  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

################################
# AWS Route53
################################

data "aws_route53_zone" "main_route53_zone" {
  name         = "example.com."
  private_zone = false
}

resource "aws_route53_record" "main_route53_record" {
  zone_id = data.aws_route53_zone.main_route53_zone.zone_id

  for_each = {
    for dvo in aws_acm_certificate.main_acm_certificate.domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      type   = dvo.resource_record_type
      record = dvo.resource_record_value
    }
  }

  allow_overwrite = true
  name            = each.value.name
  type            = each.value.type
  ttl             = 600
  records         = [each.value.record]
}

resource "aws_route53_record" "cloudfront_a_record" {
  zone_id = data.aws_route53_zone.main_route53_zone.zone_id
  name    = "images.example.com"
  type    = "A"

  alias {
    name                   = aws_cloudfront_distribution.main_cloudfront_distribution.domain_name
    zone_id                = aws_cloudfront_distribution.main_cloudfront_distribution.hosted_zone_id
    evaluate_target_health = true
  }
}

################################
# AWS Certificate Manager
################################

resource "aws_acm_certificate" "main_acm_certificate" {
  domain_name       = "images.example.com"
  validation_method = "DNS"
  key_algorithm     = "RSA_2048"

  lifecycle {
    create_before_destroy = true
  }

  region = "us-east-1"
}

resource "aws_acm_certificate_validation" "main_acm_certificate_validation" {
  depends_on = [
    aws_acm_certificate.main_acm_certificate,
    aws_route53_record.main_route53_record
  ]
  certificate_arn = aws_acm_certificate.main_acm_certificate.arn
  validation_record_fqdns = [
    for record in aws_route53_record.main_route53_record : record.fqdn
  ]
  provider = aws.virginia
}
