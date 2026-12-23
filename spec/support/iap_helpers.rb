# frozen_string_literal: true

require "base64"
require "json"
require "jwt"
require "net/http"
require "openssl"

module IapTestHelpers
  # Builds an ephemeral ECDSA P-256 certificate chain (Root -> Intermediate -> Leaf)
  # for cryptographically genuine StoreKit 2 JWS testing.
  def build_apple_jws_chain
    root_key = OpenSSL::PKey::EC.generate("prime256v1")
    root_cert = build_x509_cert(
      subject: "/C=US/O=Apple Inc./OU=Apple Certification Authority/CN=Apple Root CA - G3 Test",
      issuer_cert: nil,
      issuer_key: root_key,
      public_key: root_key,
      serial: 1,
      ca: true
    )

    inter_key = OpenSSL::PKey::EC.generate("prime256v1")
    inter_cert = build_x509_cert(
      subject: "/C=US/O=Apple Inc./CN=Apple Worldwide Developer Relations Test CA",
      issuer_cert: root_cert,
      issuer_key: root_key,
      public_key: inter_key,
      serial: 2,
      ca: true
    )

    leaf_key = OpenSSL::PKey::EC.generate("prime256v1")
    leaf_cert = build_x509_cert(
      subject: "/C=US/O=Apple Inc./CN=App Store Receipt Signing Test",
      issuer_cert: inter_cert,
      issuer_key: inter_key,
      public_key: leaf_key,
      serial: 3,
      ca: false
    )

    {
      root_cert: root_cert,
      inter_cert: inter_cert,
      leaf_cert: leaf_cert,
      leaf_key: leaf_key,
      x5c: [ leaf_cert, inter_cert, root_cert ].map { |cert| Base64.strict_encode64(cert.to_der) }
    }
  end

  def sign_apple_jws(payload, chain:, alg: "ES256")
    JWT.encode(payload, chain[:leaf_key], alg, { x5c: chain[:x5c] })
  end

  def build_google_oidc_keys(kid: "google-test-kid-1")
    rsa_key = OpenSSL::PKey::RSA.generate(2048)
    jwk = JWT::JWK.new(rsa_key, kid: kid)
    jwks = JSON.parse(JSON.generate({ keys: [ jwk.export ] }))

    {
      rsa_key: rsa_key,
      kid: kid,
      jwks: jwks
    }
  end

  def sign_google_oidc_jwt(
    keys:,
    aud: AppConfig.server_url("/webhooks/google_play"),
    iss: "https://accounts.google.com",
    email: "pubsub-invoker@example-project.iam.gserviceaccount.com",
    email_verified: true,
    exp: 10.minutes.from_now.to_i
  )
    JWT.encode(
      {
        iss: iss,
        aud: aud,
        email: email,
        email_verified: email_verified,
        exp: exp,
        iat: Time.current.to_i
      },
      keys[:rsa_key],
      "RS256",
      { kid: keys[:kid] }
    )
  end

  def build_google_service_account_json(rsa_key: OpenSSL::PKey::RSA.generate(2048))
    JSON.generate(
      client_email: "play-verifier@example-project.iam.gserviceaccount.com",
      private_key: rsa_key.to_pem,
      token_uri: "https://oauth2.googleapis.com/token"
    )
  end

  def build_http_response(code:, body:)
    body_str = body.is_a?(String) ? body : JSON.generate(body)
    instance_double(Net::HTTPResponse, code: code.to_s, body: body_str)
  end

  private

  def build_x509_cert(subject:, issuer_cert:, issuer_key:, public_key:, serial:, ca:)
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = serial
    cert.subject = OpenSSL::X509::Name.parse(subject)
    cert.issuer = issuer_cert ? issuer_cert.subject : cert.subject
    cert.public_key = public_key
    cert.not_before = Time.current - 1.hour
    cert.not_after = Time.current + 1.day

    ef = OpenSSL::X509::ExtensionFactory.new
    ef.subject_certificate = cert
    ef.issuer_certificate = issuer_cert || cert
    cert.add_extension(ef.create_extension("basicConstraints", ca ? "CA:TRUE" : "CA:FALSE", true))
    if ca
      cert.add_extension(ef.create_extension("keyUsage", "keyCertSign,cRLSign", true))
    else
      cert.add_extension(ef.create_extension("keyUsage", "digitalSignature", true))
    end
    cert.add_extension(ef.create_extension("subjectKeyIdentifier", "hash", false))
    cert.sign(issuer_key, OpenSSL::Digest.new("SHA256"))
    cert
  end
end

RSpec.configure do |config|
  config.include IapTestHelpers
end
