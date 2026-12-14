# DNS for unison-lang.org and unison.cloud.
#
# Generated once from the Route53 zones (Dec 2026) and edited by hand since --
# this file is the source of truth now. Nameservers at the registrar
# (Squarespace) point at DigitalOcean: ns1/ns2/ns3.digitalocean.com.
#
# Careful with unison.cloud: it carries the company's Google Workspace mail
# (MX, SPF, DKIM, DMARC) and the HubSpot/ConvertKit sending records. Deleting
# or mistyping those breaks email, not the website.
#
# Not served from the server here: the websites and Share UI (Netlify).
# debian.unison-lang.org (the apt repo) is static files on the server.
#
# omnified.unison.cloud is delegated to a separate Route53 zone whose purpose
# is unknown; kept so nothing breaks, remove once identified.

# Where api.unison-lang.org, api.unison.cloud and *.byoc.unison.cloud point.
# During the move from AWS the zones moved to DigitalOcean first with the
# services still on AWS; flipping serve_from_droplet is the service cutover.
# (Migration only: delete aws_ip and both variables afterwards.)
locals {
  aws_ip = "34.216.161.197" # the AWS survival box, serving since 2026-12-14
  api_ip = var.serve_from_droplet ? digitalocean_reserved_ip.unison.ip_address : local.aws_ip
}

# Test names for the droplet before cutover (migration only; delete after).
resource "digitalocean_record" "do_test" {
  for_each = toset(["api.do-test", "cloud.do-test"])
  domain   = digitalocean_domain.unison_lang_org.id
  type     = "A"
  name     = each.key
  value    = digitalocean_reserved_ip.unison.ip_address
  ttl      = 60
}

resource "digitalocean_domain" "unison_lang_org" {
  name = "unison-lang.org"
}

resource "digitalocean_record" "unison_lang_org_a" {
  domain = digitalocean_domain.unison_lang_org.id
  type   = "A"
  name   = "@"
  value  = "75.2.60.5"
  ttl    = 300
}

resource "digitalocean_record" "unison_lang_org_txt" {
  domain = digitalocean_domain.unison_lang_org.id
  type   = "TXT"
  name   = "@"
  value  = "google-site-verification=4IcHIRh3JZScLIH4X35d9m7SQZtbmJfJXhp0KDrY0rs"
  ttl    = 300
}

resource "digitalocean_record" "unison_lang_org_txt_atproto" {
  domain = digitalocean_domain.unison_lang_org.id
  type   = "TXT"
  name   = "_atproto"
  value  = "did=did:plc:i5ylt5pq2y4l6v5sc57wnv7u"
  ttl    = 300
}

resource "digitalocean_record" "unison_lang_org_a_api" { # the server
  domain = digitalocean_domain.unison_lang_org.id
  type   = "A"
  name   = "api"
  value  = local.api_ip
  ttl    = 60
}

resource "digitalocean_record" "unison_lang_org_a_debian" { # apt repo, static files on the server
  count  = var.debian_from_droplet ? 1 : 0
  domain = digitalocean_domain.unison_lang_org.id
  type   = "A"
  name   = "debian"
  value  = digitalocean_reserved_ip.unison.ip_address
  ttl    = 300
}

# The apt repo's old home, AWS CloudFront (migration only: delete these two
# and debian_from_droplet once it has moved).
resource "digitalocean_record" "unison_lang_org_cname_debian" {
  count  = var.debian_from_droplet ? 0 : 1
  domain = digitalocean_domain.unison_lang_org.id
  type   = "CNAME"
  name   = "debian"
  value  = "d1em1mzmb29g2q.cloudfront.net."
  ttl    = 300
}

resource "digitalocean_record" "unison_lang_org_cname_f124937019e0a9fcb4c66363f7319b2c_debian" {
  count  = var.debian_from_droplet ? 0 : 1
  domain = digitalocean_domain.unison_lang_org.id
  type   = "CNAME"
  name   = "_f124937019e0a9fcb4c66363f7319b2c.debian"
  value  = "_cfc367cbeb2edae47ea98e35819102ae.wzccmgtwzk.acm-validations.aws."
  ttl    = 300
}

resource "digitalocean_record" "unison_lang_org_cname_share" {
  domain = digitalocean_domain.unison_lang_org.id
  type   = "CNAME"
  name   = "share"
  value  = "unison-cloud-ui.netlify.app."
  ttl    = 300
}

resource "digitalocean_record" "unison_lang_org_cname_share_2" {
  domain = digitalocean_domain.unison_lang_org.id
  type   = "CNAME"
  name   = "*.share"
  value  = "unison-cloud-ui.netlify.app."
  ttl    = 60
}

resource "digitalocean_record" "unison_lang_org_cname_staging_share" {
  domain = digitalocean_domain.unison_lang_org.id
  type   = "CNAME"
  name   = "staging.share"
  value  = "unison-cloud-ui.netlify.app."
  ttl    = 300
}

resource "digitalocean_record" "unison_lang_org_cname_staging_share_2" {
  domain = digitalocean_domain.unison_lang_org.id
  type   = "CNAME"
  name   = "*.staging.share"
  value  = "unison-cloud-ui.netlify.app."
  ttl    = 300
}

resource "digitalocean_record" "unison_lang_org_cname_www" {
  domain = digitalocean_domain.unison_lang_org.id
  type   = "CNAME"
  name   = "www"
  value  = "unison-lang-org.netlify.app."
  ttl    = 300
}

resource "digitalocean_domain" "unison_cloud" {
  name = "unison.cloud"
}

resource "digitalocean_record" "unison_cloud_a" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "A"
  name   = "@"
  value  = "75.2.60.5"
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_mx" {
  domain   = digitalocean_domain.unison_cloud.id
  type     = "MX"
  name     = "@"
  value    = "aspmx.l.google.com."
  ttl      = 300
  priority = 1
}

resource "digitalocean_record" "unison_cloud_mx_2" {
  domain   = digitalocean_domain.unison_cloud.id
  type     = "MX"
  name     = "@"
  value    = "alt1.aspmx.l.google.com."
  ttl      = 300
  priority = 5
}

resource "digitalocean_record" "unison_cloud_mx_3" {
  domain   = digitalocean_domain.unison_cloud.id
  type     = "MX"
  name     = "@"
  value    = "alt2.aspmx.l.google.com."
  ttl      = 300
  priority = 5
}

resource "digitalocean_record" "unison_cloud_mx_4" {
  domain   = digitalocean_domain.unison_cloud.id
  type     = "MX"
  name     = "@"
  value    = "alt3.aspmx.l.google.com."
  ttl      = 300
  priority = 10
}

resource "digitalocean_record" "unison_cloud_mx_5" {
  domain   = digitalocean_domain.unison_cloud.id
  type     = "MX"
  name     = "@"
  value    = "alt4.aspmx.l.google.com."
  ttl      = 300
  priority = 10
}

resource "digitalocean_record" "unison_cloud_txt" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "TXT"
  name   = "@"
  value  = "google-site-verification=4_ZU4u2r4v4gB6wrBR6w-cpyneNgbTiS59P01MBUss0"
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_txt_2" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "TXT"
  name   = "@"
  value  = "v=spf1 include:_spf.google.com include:sendgrid.net ~all"
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_2h7gs3zlw4n6" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "2h7gs3zlw4n6"
  value  = "gv-723g53vdu6tjvh.dv.googlehosted.com."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_3w3u2ddlqran" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "3w3u2ddlqran"
  value  = "gv-qi2rd56x77i3dj.dv.googlehosted.com."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_65lid5m2vash" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "65lid5m2vash"
  value  = "gv-43n7csmngx5exq.dv.googlehosted.com."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_txt_dmarc" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "TXT"
  name   = "_dmarc"
  value  = "v=DMARC1; p=none;"
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_cka_domainkey" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "cka._domainkey"
  value  = "dkim.dm-rm4zqr0d.sg1.convertkit.com."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_txt_google_domainkey" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "TXT"
  name   = "google._domainkey"
  value  = "v=DKIM1; k=rsa; p=MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAwnwdcsrPeAxhPJS2s77Xdqk42lPFKGl1TUtLyX1akYUo0MJ1JnQ7BhfWLSgTXm0eZU9z/XgDp4dzrmOCXhHjUmqAnpaHCcp6sDAC2Kdwf+ESlDXsjOo6eBGABZzycYrY5lSbU/j1CXZFaqx9Mmu68YxkOxtVTlXodGeo2WQIM24WwFiyqyQ169563DLFMu1kSiuxIFoJxjg5dV8qtz5zdSQWV+rkvR9jxxOI+9USxxl6IJTGsfPwu5NRv7f1eUHRsRKTdohaI8p8OxvDQ9pjRzbC4YgatzDxczWmIwsFx/CBbBFwn8IN/VlWbfK3K5StAwusFc1WCINz6uNxuOHrJQIDAQAB"
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_hs1_20985172_domainkey" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "hs1-20985172._domainkey"
  value  = "unison-cloud.hs16a.dkim.hubspotemail.net."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_hs2_20985172_domainkey" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "hs2-20985172._domainkey"
  value  = "unison-cloud.hs16b.dkim.hubspotemail.net."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_a_api" { # the server
  domain = digitalocean_domain.unison_cloud.id
  type   = "A"
  name   = "api"
  value  = local.api_ip
  ttl    = 60
}

resource "digitalocean_record" "unison_cloud_cname_app" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "app"
  value  = "unison-cloud-ui.netlify.app."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_staging_app" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "staging.app"
  value  = "unison-cloud-ui.netlify.app."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_assets2" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "assets2"
  value  = "precious-tomatoes.aploconnect.com."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_byoc" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "*.byoc"
  value  = "api.unison.cloud."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_ckespa" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "ckespa"
  value  = "spf.dm-rm4zqr0d.sg1.convertkit.com."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_fazzaqydpn6l" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "fazzaqydpn6l"
  value  = "gv-cmvm64ao2mfxpi.dv.googlehosted.com."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_ftp" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "ftp"
  value  = "unison.cloud."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_ns_omnified" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "NS"
  name   = "omnified"
  value  = "ns-1656.awsdns-15.co.uk."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_ns_omnified_2" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "NS"
  name   = "omnified"
  value  = "ns-508.awsdns-63.com."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_ns_omnified_3" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "NS"
  name   = "omnified"
  value  = "ns-1507.awsdns-60.org."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_ns_omnified_4" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "NS"
  name   = "omnified"
  value  = "ns-704.awsdns-24.net."
  ttl    = 300
}

resource "digitalocean_record" "unison_cloud_cname_staging" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "staging"
  value  = "unison-cloud.netlify.app."
  ttl    = 60
}

resource "digitalocean_record" "unison_cloud_cname_www" {
  domain = digitalocean_domain.unison_cloud.id
  type   = "CNAME"
  name   = "www"
  value  = "unison-cloud.netlify.app."
  ttl    = 300
}

