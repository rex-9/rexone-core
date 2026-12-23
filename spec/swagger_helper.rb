# frozen_string_literal: true

require 'rails_helper'
require_relative 'openapi/v1'

RSpec.configure do |config|
  # Specify a root folder where Swagger JSON files are generated
  # NOTE: If you're using the rswag-api to serve API descriptions, you'll need
  # to ensure that it's configured to serve Swagger from the same folder
  config.openapi_root = Rails.root.join('swagger').to_s

  # Define one or more Swagger documents and provide global metadata for each one
  # When you run the 'rswag:specs:swaggerize' rake task, the complete Swagger will
  # be generated at the provided relative path under openapi_root
  # By default, the operations defined in spec files are added to the first
  # document below. You can override this behavior by adding a openapi_spec tag to the
  # the root example_group in your specs, e.g. describe '...', openapi_spec: 'v2/swagger.json'
  config.openapi_specs = {
    'v1/swagger.yaml' => {
      openapi: '3.0.1',
      info: {
        title: "#{AppConfig::APP_NAME} Core API",
        version: 'v1',
        description: <<~DESCRIPTION
          Production API foundation for authentication, IAM, payments, access,
          media, notifications, client observability, and AI conversations.

          Authenticated endpoints use a bearer JWT. Send `X-Platform` as `web`,
          `android`, or `ios` to select the active session, and `X-Locale` as
          `en`, or `my` to select translated response messages.
        DESCRIPTION
      },
      tags: [
        { name: 'Authentication', description: 'Account registration, confirmation, sessions, and password recovery.' },
        { name: 'Users', description: 'Authenticated user profile and effective IAM information.' },
        {
          name: 'Admin / Users',
          description: 'Admin dashboard user operations. Requires the admin role and the matching user permission.'
        },
        {
          name: 'Admin / Notifications',
          description: 'Admin notification dispatch. Requires the admin role and create_notifications permission.'
        },
        {
          name: 'Admin / User Notifications',
          description: 'Admin user notification management, status filtering, and soft deletion.'
        },
        { name: 'Admin / Accesses', description: 'Admin entitlement and access management.' },
        { name: 'Admin / IAM Permissions', description: 'Admin IAM permission operations.' },
        { name: 'Admin / IAM Roles', description: 'Admin IAM role operations.' },
        { name: 'Admin / Chat Rooms', description: 'Admin chat room operations.' },
        { name: 'Admin / Chat Messages', description: 'Admin chat message operations.' },
        { name: 'Admin / Payment Products', description: 'Admin payment product operations.' },
        { name: 'Admin / Coupons', description: 'Admin coupon creation, batch generation, redemption auditing, and lifecycle operations.' },
        { name: 'Admin / User Coupons', description: 'Admin coupon redemption auditing and usage inspection.' },
        { name: 'Admin / Feedbacks', description: 'Admin feedback review and triage.' },
        { name: 'Admin / Analytics', description: 'Admin analytics overview metrics and KPIs.' },
        { name: 'Admin / Assets', description: 'Admin asset management, upload, and media compression.' },
        { name: 'Admin / Versions', description: 'Super-admin only version CRUD with discard and restore.' },
        { name: 'Admin / User Versions', description: 'Super-admin only current user version snapshots.' },
        { name: 'Admin / AI', description: 'Admin AI profile configuration, dynamic model routing, and execution run telemetry.' },
        { name: 'Admin / Settings', description: 'Runtime application configuration registry and overrides.' },
        { name: 'Settings', description: 'Publicly readable client runtime settings.' },
        { name: 'IAM Permissions', description: 'Super-admin permission management.' },
        { name: 'IAM Roles', description: 'Role definitions and their permission assignments.' },
        { name: 'IAM User Roles', description: 'Admin-managed role assignments for users.' },
        { name: 'Payments', description: 'Products, checkout sessions, subscriptions, and transactions.' },
        { name: 'Accesses', description: 'Product-access inspection and revocation.' },
        { name: 'Versions', description: 'Public force-update check and authenticated install recording.' },
        { name: 'Feedbacks', description: 'User feedback submission and inspection.' },
        { name: 'Assets', description: 'Asset records and management.' },
        { name: 'Media', description: 'Synchronous multipart asset upload.' },
        { name: 'Chat', description: 'User chat rooms and real-time LLM-assisted conversation messages.' },
        { name: 'AI', description: 'Durable queued chat plus synchronous text utilities.' },
        { name: 'Speech', description: 'Text-to-speech synthesis and speech-to-text transcription.' },
        { name: 'Client Logs', description: 'Client error ingestion and authorized operational review.' },
        { name: 'Webhooks', description: 'Provider-signed inbound webhooks.' }
      ],
      components: {
        schemas: Openapi::V1::SCHEMAS,
        securitySchemes: {
          bearerAuth: {
            type: :http,
            scheme: :bearer,
            bearerFormat: :JWT
          }
        }
      },
      paths: Openapi::V1::PATHS,
      servers: [
        {
          url: '/',
          description: 'Current API server'
        }
      ]
    }
  }

  # Specify the format of the output Swagger file when running 'rswag:specs:swaggerize'.
  # The openapi_specs configuration option has the filename including format in
  # the key, this may want to be changed to avoid putting yaml in json files.
  # Defaults to json. Accepts ':json' and ':yaml'.
  config.openapi_format = :yaml
end
