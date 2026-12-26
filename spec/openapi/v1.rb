# frozen_string_literal: true

module Openapi
  module V1
    module_function

    JSON_CONTENT = "application/json"
    UUID = { type: :string, format: :uuid }.freeze
    DATE_TIME = { type: :string, format: "date-time", nullable: true }.freeze
    SECURITY = [ { bearerAuth: [] } ].freeze
    STATUSES = Chat::Message::STATUSES.values.freeze
    AI_ROLES = [ AiConstants::ChatRole::USER, AiConstants::ChatRole::ASSISTANT ].freeze
    LOG_SEVERITIES = Client::Log.severities.keys.freeze
    LOG_PLATFORMS = Client::Log.platforms.keys.freeze
    LOG_ENVIRONMENTS = Client::Log.environments.keys.freeze

    def ref(name)
      { "$ref": "#/components/schemas/#{name}" }
    end

    def json(schema)
      { content: { JSON_CONTENT => { schema: schema } } }
    end

    def response(description, schema = ref(:response))
      { description: description }.merge(json(schema))
    end

    def request(schema, required: true)
      {
        required: required,
        content: { JSON_CONTENT => { schema: schema } }
      }
    end

    def operation(tags:, summary:, description: nil, success: 200, body: nil, parameters: [],
                  security: SECURITY, errors: [ 401, 422 ], success_schema: nil)
      operation = {
        tags: Array(tags),
        summary: summary,
        parameters: parameters,
        responses: {
          success.to_s => response(
            success == 201 ? "Created" : "Successful response",
            success_schema || ref(:response)
          )
        }
      }
      operation[:description] = description if description
      operation[:security] = security unless security.nil?
      operation[:requestBody] = request(body) if body
      errors.each do |status|
        operation[:responses][status.to_s] = response(
          Rack::Utils::HTTP_STATUS_CODES.fetch(status),
          ref(:error_response)
        )
      end
      operation
    end

    def object(required: [], **properties)
      { type: :object, properties: properties, required: required }
    end

    def json_api_resource(type, attributes_schema, relationships: nil)
      props = {
        id: UUID,
        type: { type: :string, example: type.to_s },
        attributes: attributes_schema
      }
      props[:relationships] = relationships if relationships
      object(
        required: %i[id type attributes],
        **props
      )
    end

    def path_parameter(name, description = nil)
      {
        name: name,
        in: :path,
        required: true,
        description: description,
        schema: UUID
      }.compact
    end

    def query_parameter(name, type: :string, required: false, description: nil, **schema)
      {
        name: name,
        in: :query,
        required: required,
        description: description,
        schema: { type: type }.merge(schema)
      }.compact
    end

    def standard_crud(path:, tag:, schema:, writable: nil)
      writable ||= schema
      {
        path => {
          get: operation(tags: tag, summary: "List #{tag.downcase}"),
          post: operation(
            tags: tag,
            summary: "Create #{tag.downcase.singularize}",
            success: 201,
            body: ref(writable),
            errors: [ 401, 403, 422 ]
          )
        },
        "#{path}/{id}" => {
          get: operation(
            tags: tag,
            summary: "Get #{tag.downcase.singularize}",
            parameters: [ path_parameter(:id) ],
            errors: [ 401, 403, 404 ]
          ),
          patch: operation(
            tags: tag,
            summary: "Update #{tag.downcase.singularize}",
            body: ref(writable),
            parameters: [ path_parameter(:id) ],
            errors: [ 401, 403, 404, 422 ]
          ),
          delete: operation(
            tags: tag,
            summary: "Delete #{tag.downcase.singularize}",
            parameters: [ path_parameter(:id) ],
            errors: [ 401, 403, 404 ]
          )
        }
      }
    end

    SCHEMAS = {
      async_operation: object(
        required: %i[operation_id operation_type operation_status link],
        operation_id: { type: :string, description: "Stable identifier shared by every lifecycle update." },
        operation_type: {
          type: :string,
          enum: NotificationConstants::OperationType::ALL
        },
        operation_status: { type: :string, enum: NotificationConstants::OperationStatus::ALL },
        link: { type: :string, description: "Client route for the affected resource." }
      ),
      signup_request: object(
        required: [ :user ],
        user: object(
          required: %i[username name email password password_confirmation],
          username: { type: :string, pattern: "^[a-z0-9_]+$", example: "elden_lord" },
          name: { type: :string, maxLength: 50, example: "Elden Lord" },
          email: { type: :string, format: :email, example: "lord@example.com" },
          password: { type: :string, format: :password, minLength: 6, writeOnly: true },
          password_confirmation: { type: :string, format: :password, minLength: 6, writeOnly: true }
        )
      ),
      signin_request: object(
        required: [ :user ],
        user: object(
          required: %i[signin_key password],
          signin_key: { type: :string, description: "Email address or username", example: "elden_lord" },
          password: { type: :string, format: :password, writeOnly: true }
        )
      ),
      token_signin_request: object(
        required: [ :token ],
        token: { type: :string, writeOnly: true, description: "One-time account sign-in token." }
      ),
      google_signin_request: object(
        required: [ :token ],
        token: { type: :string, writeOnly: true, description: "Google identity token." }
      ),
      google_registration_request: object(
        required: %i[challenge_token password],
        challenge_token: { type: :string, writeOnly: true },
        password: { type: :string, format: :password, minLength: 6, writeOnly: true }
      ),
      confirmation_code_request: object(
        required: [ :signin_key ],
        signin_key: { type: :string, description: "Email address or username." }
      ),
      confirmation_verify_request: object(
        required: %i[signin_key confirmation_code],
        signin_key: { type: :string, description: "Email address or username." },
        confirmation_code: { type: :string, pattern: "^[0-9]{6}$", example: "123456" }
      ),
      forgot_password_request: object(
        required: [ :email ],
        email: { type: :string, format: :email }
      ),
      reset_password_request: object(
        required: [ :user ],
        user: object(
          required: %i[reset_password_token password password_confirmation],
          reset_password_token: { type: :string, writeOnly: true },
          password: { type: :string, format: :password, minLength: 6, writeOnly: true },
          password_confirmation: { type: :string, format: :password, minLength: 6, writeOnly: true }
        )
      ),
      role_request: object(
        required: [ :name ],
        name: {
          type: :string,
          pattern: "^[a-z0-9_]+$",
          example: "content_admin",
          description: "Custom role name containing only lowercase ASCII letters, digits, and underscores."
        },
        description: { type: :string, nullable: true },
        permission_ids: {
          type: :array,
          uniqueItems: true,
          items: UUID,
          description: "Permission UUIDs assigned to the role."
        }
      ),
      permission_request: object(
        action: { type: :string, enum: Iam::Permission::ACTIONS, example: "read" },
        resource: { type: :string, enum: Iam::Permission::RESOURCES, example: "users" }
      ),
      admin_user_request: object(
        required: [ :user ],
        user: object(
          username: { type: :string, pattern: "^[a-z0-9_]+$", example: "admin_created" },
          name: { type: :string, maxLength: 50, example: "Admin Created" },
          email: { type: :string, format: :email, example: "admin-created@example.com" },
          avatar_asset_id: UUID.merge(nullable: true)
        )
      ),
      current_user_update_request: object(
        required: [ :user ],
        user: object(
          name: { type: :string, maxLength: 50, example: "Alice Updated" },
          username: {
            type: :string,
            minLength: 3,
            maxLength: 30,
            pattern: "^[a-z0-9_]+$",
            example: "alice_new"
          }
        )
      ),
      user_version_request: object(
        required: [ :user_version ],
        user_version: object(
          required: [ :version ],
          version: { type: :string, example: "1.2.0", description: "Client marketing semver x.y.z" },
          build_number: { type: :integer, minimum: 1, nullable: true, example: 84, description: "Optional client build number" }
        )
      ),
      admin_version_request: object(
        required: [ :version ],
        version: object(
          number: { type: :string, example: "1.2.0", description: "Marketing semver x.y.z" },
          title: { type: :string, example: "Spring release" },
          description: { type: :string, nullable: true, example: "Release notes" },
          is_force_update: { type: :boolean, example: false },
          status: { type: :string, enum: VersionConstants::Status::ALL, example: "draft" },
          ios_build_number: { type: :integer, minimum: 1, nullable: true, example: 90 },
          android_build_number: { type: :integer, minimum: 1, nullable: true, example: 84 },
          metadata: ref(:client_version_metadata)
        )
      ),
      admin_chat_room_request: object(
        required: [ :room ],
        room: object(
          required: [ :title ],
          title: { type: :string, minLength: 1, example: "Support chat" }
        )
      ),
      admin_chat_message_request: object(
        required: [ :message ],
        message: object(
          role: { type: :string, enum: AI_ROLES },
          content: { type: :string, minLength: 1, example: "Updated message content" }
        )
      ),
      admin_product_request: object(
        required: [ :product ],
        product: object(
          required: %i[name unit_amount currency],
          name: { type: :string, minLength: 1, example: "Premium Access" },
          description: { type: :string, nullable: true, example: "Unlocks premium features." },
          unit_amount: {
            type: :integer,
            minimum: 0,
            description: "Amount in the smallest currency unit, for example cents. Use 0 for a free product."
          },
          currency: { type: :string, enum: Payment::Product.currencies.values, example: "usd" },
          interval: {
            type: :string,
            nullable: true,
            enum: Payment::Product.intervals.values + [ nil ],
            description: "Use null for one-time products."
          },
          enable_stripe: { type: :boolean, default: true, description: "Enable Stripe checkout and catalog sync for this product." },
          consumable: { type: :boolean, default: false, description: "True for repeatable consumable in-app purchases." },
          google_play_product_id: { type: :string, nullable: true, example: "monthly_tier1" },
          app_store_product_id: { type: :string, nullable: true, example: "monthly_tier1" },
          active: { type: :boolean, default: true }
        )
      ),
      admin_coupon_request: object(
        required: [ :coupon ],
        coupon: object(
          required: %i[title code coupon_type amount],
          title: { type: :string, example: "Summer Promo" },
          description: { type: :string, nullable: true },
          code: { type: :string, example: "SUMMER20", pattern: "^[A-Z0-9]+$" },
          coupon_type: { type: :string, enum: %w[percentage fixed], example: "percentage" },
          amount: { type: :integer, minimum: 1, example: 20 },
          currency: { type: :string, nullable: true, enum: %w[usd mmk sgd], example: "usd" },
          max_usage: { type: :integer, minimum: 0, default: 0 },
          max_usage_per_user: { type: :integer, minimum: 0, default: 1 },
          expires_at: DATE_TIME,
          referrer_id: UUID.merge(nullable: true),
          active: { type: :boolean, default: true },
          metadata: ref(:coupon_metadata),
          target_role_ids: { type: :array, items: UUID, default: [] },
          target_user_ids: { type: :array, items: UUID, default: [] },
          target_user_emails: { type: :array, items: { type: :string, format: :email }, default: [] },
          target_product_ids: { type: :array, items: UUID, default: [] }
        )
      ),
      admin_coupon_update_request: object(
        required: [ :coupon ],
        coupon: object(
          title: { type: :string, example: "Summer Promo" },
          description: { type: :string, nullable: true },
          max_usage_per_user: { type: :integer, minimum: 0, default: 1 },
          referrer_id: UUID.merge(nullable: true),
          active: { type: :boolean, default: true },
          metadata: ref(:coupon_metadata),
          target_role_ids: { type: :array, items: UUID, default: [] },
          target_user_ids: { type: :array, items: UUID, default: [] },
          target_user_emails: { type: :array, items: { type: :string, format: :email }, default: [] },
          target_product_ids: { type: :array, items: UUID, default: [] }
        )
      ),
      admin_coupon_batch_request: object(
        required: %i[count prefix coupon],
        count: { type: :integer, minimum: 1, maximum: 500, example: 50 },
        prefix: { type: :string, example: "VIP", pattern: "^[A-Z0-9]+$" },
        coupon: object(
          required: %i[title coupon_type amount],
          title: { type: :string, example: "VIP Promo" },
          description: { type: :string, nullable: true },
          coupon_type: { type: :string, enum: %w[percentage fixed], example: "percentage" },
          amount: { type: :integer, minimum: 1, example: 15 },
          currency: { type: :string, nullable: true, enum: %w[usd mmk sgd], example: "usd" },
          max_usage: { type: :integer, minimum: 0, default: 1 },
          max_usage_per_user: { type: :integer, minimum: 0, default: 1 },
          expires_at: DATE_TIME,
          referrer_id: UUID.merge(nullable: true),
          active: { type: :boolean, default: true },
          metadata: ref(:coupon_metadata),
          target_role_ids: { type: :array, items: UUID, default: [] },
          target_user_ids: { type: :array, items: UUID, default: [] },
          target_user_emails: { type: :array, items: { type: :string, format: :email }, default: [] },
          target_product_ids: { type: :array, items: UUID, default: [] }
        )
      ),
      admin_access_request: object(
        required: [ :access ],
        access: object(
          code: {
            type: :string,
            nullable: true,
            example: "A1b2C3d4E5",
            description: "10-character unique product code (preferred), or product_id."
          },
          product_id: UUID.merge(nullable: true, description: "Product UUID (alternative to code)."),
          emails: {
            type: :array,
            nullable: true,
            items: { type: :string, format: :email },
            description: "List of recipient user emails to grant entitlement to."
          },
          usernames: {
            type: :array,
            nullable: true,
            items: { type: :string },
            description: "List of recipient usernames to grant entitlement to."
          },
          user_id: UUID.merge(nullable: true, description: "Single recipient user UUID (alternative to emails/usernames)."),
          days: {
            type: :integer,
            minimum: 1,
            nullable: true,
            example: 30,
            description: "Entitlement duration in days. Pass null or omit for lifetime access."
          },
          expires_at: {
            type: :string,
            format: "date-time",
            nullable: true,
            description: "Explicit expiration timestamp. Calculated from days if omitted."
          }
        )
      ),
      admin_access_update_request: object(
        required: [ :access ],
        access: object(
          days: { type: :integer, minimum: 1, nullable: true, example: 30 },
          expires_at: { type: :string, format: "date-time", nullable: true },
          status: { type: :string, nullable: true, enum: AccessConstants::AccessStatus::ALL }
        )
      ),
      feedback_request: object(
        required: [ :feedback ],
        feedback: object(
          required: [ :content ],
          content: { type: :string, example: "The checkout flow is very smooth!" },
          rating: { type: :integer, minimum: 1, maximum: 10, nullable: true, example: 10 },
          category: { type: :string, nullable: true, example: "general" },
          priority: { type: :string, nullable: true, example: "normal" },
          platform: { type: :string, nullable: true, example: "web" },
          app_version: {
            type: :string,
            nullable: true,
            example: "1.0.0",
            description: "Client marketing semver. Looked up against versions.number and stored as version_id. Unknown or missing leaves version_id null."
          },
          os: { type: :string, nullable: true, example: "mac" },
          device: { type: :string, nullable: true, example: "MacBookPro" },
          browser: { type: :string, nullable: true, example: "Chrome" },
          page: { type: :string, nullable: true, example: "/home" },
          metadata: ref(:feedback_metadata)
        )
      ),
      admin_feedback_update_request: object(
        required: [ :feedback ],
        feedback: object(
          status: { type: :string, nullable: true, example: "resolved" },
          category: { type: :string, nullable: true },
          priority: { type: :string, nullable: true },
          admin_notes: { type: :string, nullable: true }
        )
      ),
      admin_setting_update_request: object(
        required: [ :setting ],
        setting: object(
          required: [ :value ],
          value: { type: :string, description: "New setting value encoded as string (booleans accept true/false)." }
        )
      ),
      asset_request: object(
        required: [ :asset ],
        asset: object(
          name: { type: :string, nullable: true },
          title: { type: :string, nullable: true },
          description: { type: :string, nullable: true },
          storage_key: { type: :string, nullable: true },
          type: { type: :string, nullable: true },
          format: { type: :string, nullable: true },
          source: { type: :string, nullable: true },
          assetable_type: { type: :string, nullable: true },
          assetable_id: UUID.merge(nullable: true),
          size_bytes: { type: :integer, nullable: true },
          duration_secs: { type: :integer, nullable: true },
          extension: { type: :string, nullable: true },
          metadata: ref(:asset_metadata)
        )
      ),
      asset_update_request: object(
        required: [ :asset ],
        asset: object(
          name: { type: :string, nullable: true },
          title: { type: :string, nullable: true },
          description: { type: :string, nullable: true },
          storage_key: { type: :string, nullable: true },
          type: { type: :string, nullable: true },
          format: { type: :string, nullable: true },
          source: { type: :string, nullable: true },
          assetable_type: { type: :string, nullable: true },
          assetable_id: UUID.merge(nullable: true),
          size_bytes: { type: :integer, nullable: true },
          duration_secs: { type: :integer, nullable: true },
          extension: { type: :string, nullable: true },
          metadata: ref(:asset_metadata)
        )
      ),
      user_role_request: object(
        required: [ :role_id ],
        role_id: UUID.merge(description: "Role UUID to assign to the path user.")
      ),
      role_user_request: object(
        required: [ :user_id ],
        user_id: UUID.merge(description: "User UUID to assign to the path role.")
      ),
      client_log_metadata: object(
        app_version: { type: :string, nullable: true },
        component: { type: :string, nullable: true },
        action: { type: :string, nullable: true },
        endpoint: { type: :string, nullable: true },
        attempt: { type: :integer, nullable: true },
        user_id: UUID.merge(nullable: true),
        status_code: { type: :integer, nullable: true },
        error_type: { type: :string, nullable: true }
      ),
      client_log_request: object(
        required: [ :log ],
        log: object(
          required: [ :message ],
          message: { type: :string, example: "Checkout request failed" },
          severity: { type: :string, enum: LOG_SEVERITIES, default: "error" },
          platform: { type: :string, enum: LOG_PLATFORMS, nullable: true },
          environment: { type: :string, enum: LOG_ENVIRONMENTS, nullable: true },
          app_version: {
            type: :string,
            nullable: true,
            description: "Client marketing semver. Looked up against versions.number and stored as version_id. Unknown or missing leaves version_id null."
          },
          browser: { type: :string, nullable: true },
          user_agent: { type: :string, nullable: true },
          os: { type: :string, nullable: true },
          os_version: { type: :string, nullable: true },
          device: { type: :string, nullable: true },
          url: { type: :string, format: :uri, nullable: true },
          method: { type: :string, example: "POST", nullable: true },
          metadata: ref(:client_log_metadata),
          stack_trace: { type: :array, items: { type: :string } },
          local_storage_keys: { type: :array, items: { type: :string } },
          session_storage_keys: { type: :array, items: { type: :string } },
          cookies: {
            type: :object,
            description: "Cookie names and diagnostic values. Do not submit authentication cookies or secrets.",
            additionalProperties: { type: :string }
          }
        )
      ),
      notification_request: object(
        required: %i[event audience channels],
        event: {
          type: :string,
          description: "Notification event or UUID whose server-side template supplies the title and message."
        },
        audience: {
          description: "Use exactly one audience shape. Role matches use OR semantics and each user is notified once.",
          oneOf: [
            object(
              required: %i[type user_ids],
              type: { type: :string, enum: [ "users" ] },
              user_ids: { type: :array, minItems: 1, uniqueItems: true, items: UUID }
            ),
            object(
              required: %i[type role_ids],
              type: { type: :string, enum: [ "roles" ] },
              role_ids: { type: :array, minItems: 1, uniqueItems: true, items: UUID }
            ),
            object(required: [ :type ], type: { type: :string, enum: [ "all" ] })
          ]
        },
        channels: {
          type: :array,
          minItems: 1,
          uniqueItems: true,
          items: { type: :string, enum: NotificationService::Center::CHANNELS },
          description: "One or more delivery channels: socket, push, or email."
        }
      ),
      notification_template_request: object(
        required: %i[event name category],
        event: { type: :string },
        name: { type: :string },
        description: { type: :string, nullable: true },
        category: { type: :string },
        link: {
          type: :string,
          nullable: true,
          pattern: "^(?:/(?:home|profile|payment|ai)|https://.+)$",
          description: "Optional shared in-app route or absolute HTTPS external destination."
        },
        cta_text: { type: :string, nullable: true },
        clients: {
          type: :array,
          minItems: 1,
          uniqueItems: true,
          items: { type: :string, pattern: "^[a-z][a-z0-9_]*$" },
          default: NotificationConstants::Client::DEFAULT,
          description: "Clients allowed to receive this in-app notification, such as web or mobile."
        },
        admin: { type: :boolean },
        metadata: ref(:notification_metadata),
        in_app_title: { type: :string, nullable: true },
        in_app_body: { type: :string, nullable: true },
        push_title: { type: :string, nullable: true },
        push_body: { type: :string, nullable: true },
        push_template_id: { type: :string, nullable: true },
        email_subject: { type: :string, nullable: true },
        email_body: { type: :string, nullable: true },
        email_template_id: { type: :string, nullable: true }
      ),
      id_batch_request: object(
        required: [ :ids ],
        ids: { type: :array, minItems: 1, uniqueItems: true, items: UUID }
      ),
      asset_upload_request: object(
        required: [ :file ],
        file: { type: :string, format: :binary },
        title: { type: :string, description: "Human-friendly display name (defaults to original filename)." },
        description: { type: :string, description: "Optional description or notes for the asset." },
        type: {
          type: :string,
          default: "general",
          enum: AssetConstants::AssetType::ALL,
          description: "Asset classification."
        },
        assetable_type: {
          type: :string,
          description: "Resource model name: user, course, lesson, monastery, teacher, message."
        },
        assetable_id: UUID.merge(description: "UUID of the linked resource."),
        duration_secs: { type: :integer, description: "Duration in seconds for audio / video files." },
        size_bytes: { type: :integer, description: "Exact file size in bytes." }
      ),
      direct_upload_init_request: object(
        required: %i[filename size_bytes],
        filename: { type: :string, description: "Original client filename with extension." },
        size_bytes: { type: :integer, description: "Exact file size in bytes." },
        content_type: { type: :string, description: "Optional MIME content type for presigned PUT headers." },
        title: { type: :string, description: "Optional display title (defaults to filename)." },
        description: { type: :string, description: "Optional asset description." },
        type: { type: :string, default: "general", enum: AssetConstants::AssetType::ALL },
        assetable_type: { type: :string, description: "Optional polymorphic target type." },
        assetable_id: UUID.merge(description: "Optional polymorphic target UUID."),
        parent_asset_id: UUID.merge(description: "Optional parent asset UUID (admin thumbnail/subtitle uploads)."),
        duration_secs: { type: :integer, description: "Optional audio/video duration in seconds." }
      ),
      direct_upload_parts_request: object(
        required: [ :part_numbers ],
        part_numbers: {
          type: :array,
          minItems: 1,
          items: { type: :integer },
          description: "1-based part numbers requiring fresh presigned PUT URLs."
        }
      ),
      direct_upload_complete_request: object(
        parts: {
          type: :array,
          items: object(
            required: %i[part_number etag],
            part_number: { type: :integer },
            etag: { type: :string }
          ),
          description: "Completed part numbers and ETags (required for multipart strategy)."
        }
      ),
      asset_thumbnail_upload_request: object(
        required: [ :file ],
        file: { type: :string, format: :binary, description: "Image upload limited by MEDIA_MAX_IMAGE_SIZE_MB." }
      ),
      asset_subtitle_upload_request: object(
        required: [ :file ],
        file: { type: :string, format: :binary, description: "SRT upload limited by MEDIA_MAX_OTHER_SIZE_MB." }
      ),
      checkout_session_request: object(
        required: %i[product_id success_url cancel_url],
        product_id: UUID,
        success_url: { type: :string, format: :uri, description: "Client URL used by Stripe after success." },
        cancel_url: { type: :string, format: :uri, description: "Client URL used by Stripe after cancellation." },
        coupon_code: { type: :string, nullable: true, description: "Optional coupon or promo code applied to checkout session." }
      ),
      coupon_validate_request: object(
        required: %i[code product_id],
        code: { type: :string, example: "SAVE20", description: "Coupon or promo code." },
        product_id: UUID.merge(description: "Target product UUID.")
      ),
      payment_verify_request: object(
        required: %i[provider],
        product_id: UUID.merge(nullable: true, description: "Target product UUID (required if store_product_id is omitted)."),
        store_product_id: { type: :string, nullable: true, description: "Store product SKU (used for Restore Purchases when product_id is omitted)." },
        provider: {
          type: :string,
          enum: PaymentConstants::Provider::IN_APP,
          description: "In-app purchase provider (google_play or app_store)."
        },
        transaction_id: { type: :string, nullable: true, description: "Optional store transaction or order ID." },
        purchase_token: { type: :string, nullable: true, description: "Google Play purchase token." },
        receipt_data: { type: :string, nullable: true, description: "Signed StoreKit 2 JWS transaction receipt." },
        package_name: { type: :string, nullable: true, description: "Android package name or iOS bundle identifier." },
        metadata: ref(:purchase_metadata)
      ),
      ai_chat_request: object(
        required: [ :message ],
        message: { type: :string, minLength: 1 },
        room_id: UUID.merge(description: "Existing owned room UUID. Omit to use or create the current room."),
        profile_key: {
          type: :string,
          nullable: true,
          description: "Server-controlled AI profile key (or resolved via leading slash command like /summarize). Raw provider parameters are not accepted from clients."
        },
        asset_ids: {
          type: :array,
          items: UUID,
          maxItems: 4,
          description: "Up to 4 owned unattached image, document, or audio asset UUIDs to attach to this turn."
        },
        locale: {
          type: :string,
          nullable: true,
          description: "Requested locale code (e.g. en, my) for reply notifications."
        },
        context: {
          type: :object,
          nullable: true,
          additionalProperties: true,
          description: "Optional structured metadata attached to the chat turn."
        }
      ),
      ai_rename_request: object(
        required: [ :title ],
        title: { type: :string, minLength: 1 },
        room_id: UUID.merge(description: "Owned room UUID. Omit to use the current room.")
      ),
      ai_room_update_request: object(
        required: [ :title ],
        title: { type: :string, minLength: 1 }
      ),
      ai_message_update_request: object(
        required: [ :content ],
        content: { type: :string, minLength: 1 }
      ),
      ai_room_request: object(
        title: { type: :string, minLength: 1, description: "Omit to use the translated default room title." }
      ),
      ai_profile_settings: object(
        top_p: { type: :number, format: :float, minimum: 0, maximum: 1, nullable: true },
        presence_penalty: { type: :number, format: :float, minimum: -2, maximum: 2, nullable: true },
        frequency_penalty: { type: :number, format: :float, minimum: -2, maximum: 2, nullable: true },
        stop_sequences: { type: :array, items: { type: :string }, nullable: true }
      ),
      ai_profile_create_request: object(
        required: [ :profile ],
        profile: object(
          required: %i[key name model],
          key: { type: :string, minLength: 1 },
          name: { type: :string, minLength: 1 },
          provider: { type: :string, enum: AiConstants::Provider::ALL },
          enabled: { type: :boolean },
          model: { type: :string, minLength: 1 },
          input_cost_per_million: { type: :number, format: :float, minimum: 0, nullable: true },
          cached_cost_per_million: { type: :number, format: :float, minimum: 0, nullable: true },
          output_cost_per_million: { type: :number, format: :float, minimum: 0, nullable: true },
          temperature: { type: :number, format: :float, minimum: 0, maximum: 2 },
          max_output_tokens: { type: :integer, minimum: 1 },
          context_max_tokens: { type: :integer, minimum: 1 },
          history_max_messages: { type: :integer, minimum: 1 },
          timeout_seconds: { type: :integer, minimum: 1 },
          system_prompt: { type: :string, nullable: true },
          settings: ref(:ai_profile_settings)
        )
      ),
      ai_profile_update_request: object(
        required: [ :profile ],
        profile: object(
          key: { type: :string, minLength: 1 },
          provider: { type: :string, enum: AiConstants::Provider::ALL },
          name: { type: :string, minLength: 1 },
          enabled: { type: :boolean },
          model: { type: :string, minLength: 1 },
          input_cost_per_million: { type: :number, format: :float, minimum: 0, nullable: true },
          cached_cost_per_million: { type: :number, format: :float, minimum: 0, nullable: true },
          output_cost_per_million: { type: :number, format: :float, minimum: 0, nullable: true },
          temperature: { type: :number, format: :float, minimum: 0, maximum: 2 },
          max_output_tokens: { type: :integer, minimum: 1 },
          context_max_tokens: { type: :integer, minimum: 1 },
          history_max_messages: { type: :integer, minimum: 1 },
          timeout_seconds: { type: :integer, minimum: 1 },
          system_prompt: { type: :string, nullable: true },
          settings: ref(:ai_profile_settings)
        )
      ),
      ai_price_create_request: object(
        required: [ :price ],
        price: object(
          required: %i[provider model input_cost_per_million output_cost_per_million],
          provider: { type: :string, minLength: 1 },
          model: { type: :string, minLength: 1 },
          currency: { type: :string, minLength: 1 },
          input_cost_per_million: { type: :number, format: :float, minimum: 0 },
          cached_cost_per_million: { type: :number, format: :float, minimum: 0, nullable: true },
          output_cost_per_million: { type: :number, format: :float, minimum: 0 }
        )
      ),
      ai_price_update_request: object(
        required: [ :price ],
        price: object(
          provider: { type: :string, minLength: 1 },
          model: { type: :string, minLength: 1 },
          currency: { type: :string, minLength: 1 },
          input_cost_per_million: { type: :number, format: :float, minimum: 0 },
          cached_cost_per_million: { type: :number, format: :float, minimum: 0, nullable: true },
          output_cost_per_million: { type: :number, format: :float, minimum: 0 }
        )
      ),
      ai_text_request: object(
        required: [ :text ],
        text: { type: :string, minLength: 1 }
      ),
      ai_translate_request: object(
        required: %i[text language],
        text: { type: :string, minLength: 1 },
        language: {
          type: :string,
          minLength: 1,
          description: "Natural-language target such as English, Myanmar, Japanese, or Spanish; not a fixed enum."
        }
      ),
      ai_analyze_request: object(
        required: [ :text ],
        text: { type: :string, minLength: 1 },
        type: { type: :string, enum: AiConstants::AnalysisType::ALL, default: AiConstants::AnalysisType::SENTIMENT }
      ),
      speech_tts_request: object(
        text: {
          type: :string,
          minLength: 1,
          description: "Required for sync MP3 responses. Ignored when message_id is present."
        },
        message_id: {
          type: :string,
          format: :uuid,
          description: "Queue async TTS for a chat message owned by the current user. Text comes from the message content."
        },
        voice_name: {
          type: :string,
          description: "Provider voice name for sync TTS only. Omit to use the provider default. camelCase voiceName is not accepted."
        }
      ),
      speech_tts_queued_data: object(
        required: %i[message_id room_id status job_id],
        message_id: UUID,
        room_id: UUID,
        status: { type: :string, enum: Chat::Message::STATUSES.values },
        job_id: { type: :string }
      ),
      speech_tts_queued_response: object(
        required: [ :status ],
        status: object(
          required: %i[code success message],
          code: { type: :integer, example: 200 },
          success: { type: :boolean, example: true },
          message: { type: :string }
        ),
        data: ref(:speech_tts_queued_data)
      ),
      speech_tts_ready_notification_data: object(
        required: %i[type room_id message_id assets],
        type: { type: :string, enum: [ NotificationConstants::NotificationType::TTS_READY ] },
        room_id: UUID,
        message_id: UUID,
        assets: {
          type: :array,
          description: "Full Asset objects for this message. Play TTS via the audio item's url.",
          items: ref(:asset)
        }
      ),
      speech_tts_failed_notification_data: object(
        required: %i[type room_id message_id],
        type: { type: :string, enum: [ NotificationConstants::NotificationType::TTS_FAILED ] },
        room_id: UUID,
        message_id: UUID,
        assets: {
          type: :array,
          description: "Empty when TTS fails before an asset is saved.",
          items: ref(:asset)
        }
      ),
      speech_stt_file_request: object(
        required: [ :audio ],
        audio: { type: :string, format: :binary, description: "Audio file. Takes precedence over audio_url when both are sent." },
        language: { type: :string, nullable: true, description: "Optional BCP-47 language hint (e.g. en-US, my-MM)." }
      ),
      speech_stt_url_request: object(
        required: [ :audio_url ],
        audio_url: {
          type: :string,
          format: :uri,
          minLength: 1,
          description: "Used when no audio file is uploaded. camelCase audioUrl is not accepted."
        },
        language: { type: :string, nullable: true, description: "Optional BCP-47 language hint (e.g. en-US, my-MM)." }
      ),
      speech_stt_data: object(
        required: [ :text ],
        text: { type: :string }
      ),
      speech_stt_response: object(
        required: [ :status ],
        status: object(
          required: %i[code success message],
          code: { type: :integer, example: 200 },
          success: { type: :boolean, example: true },
          message: { type: :string }
        ),
        data: ref(:speech_stt_data)
      ),
      ai_message_metadata: object(
        status: { type: :string, enum: STATUSES, description: "Processing state; set on queued user messages." },
        system_prompt: { type: :string, nullable: true },
        temperature: { type: :number, format: :float, nullable: true },
        max_tokens: { type: :integer, nullable: true },
        assistant_message_id: UUID.merge(nullable: true),
        error: { type: :string, nullable: true },
        usage: { type: :object, nullable: true, additionalProperties: true, description: "Provider token usage counters." },
        model: { type: :string, nullable: true, description: "Provider model identifier used for the response." },
        tts_status: { type: :string, enum: STATUSES, nullable: true, description: "Async TTS state for assistant messages." },
        tts_error: { type: :string, nullable: true, description: "Last TTS failure message when tts_status is failed or processing." }
      ),
      coupon_metadata: object(
        status: { type: :string, enum: PaymentConstants::SyncStatus::ALL, nullable: true },
        sync_error: { type: :string, nullable: true },
        failed_at: DATE_TIME,
        synced_at: DATE_TIME
      ),
      purchase_metadata: object(
        coupon_id: UUID.merge(nullable: true),
        order_id: { type: :string, nullable: true }
      ),
      subscription_metadata: object(
        coupon_id: UUID.merge(nullable: true),
        cancel_reason: { type: :string, nullable: true }
      ),
      ai_run_metadata: object(
        endpoint: { type: :string, nullable: true },
        room_id: UUID.merge(nullable: true),
        language: { type: :string, nullable: true },
        analysis_type: { type: :string, nullable: true },
        cached_tokens: { type: :integer, nullable: true }
      ),
      client_version_metadata: object(
        release_notes: { type: :string, nullable: true },
        min_os_version: { type: :string, nullable: true }
      ),
      feedback_metadata: object(
        app_version: { type: :string, nullable: true },
        locale: { type: :string, nullable: true },
        user_agent: { type: :string, nullable: true },
        viewport: { type: :string, nullable: true }
      ),
      asset_metadata: object(
        width: { type: :integer, nullable: true },
        height: { type: :integer, nullable: true },
        duration_secs: { type: :integer, nullable: true },
        bitrate: { type: :integer, nullable: true },
        channels: { type: :integer, nullable: true },
        sample_rate: { type: :integer, nullable: true },
        fps: { type: :number, nullable: true },
        codec: { type: :string, nullable: true },
        language: { type: :string, nullable: true },
        content: { type: :string, nullable: true },
        original_filename: { type: :string, nullable: true }
      ),
      chat_room_metadata: object(
        topic: { type: :string, nullable: true },
        context_summary: { type: :string, nullable: true }
      ),
      notification_metadata: object(
        source: { type: :string, nullable: true },
        product_name: { type: :string, nullable: true },
        active_until: { type: :string, nullable: true },
        amount: { type: :string, nullable: true },
        currency: { type: :string, nullable: true }
      ),
      user_notification_metadata: object(
        type: { type: :string, nullable: true },
        source: { type: :string, nullable: true },
        user_name: { type: :string, nullable: true },
        time: { type: :string, nullable: true },
        cta_text: { type: :string, nullable: true },
        error: { type: :string, nullable: true },
        assets: { type: :array, items: { type: :object, additionalProperties: true }, nullable: true },
        product_name: { type: :string, nullable: true },
        active_until: { type: :string, nullable: true },
        amount: { type: :string, nullable: true },
        currency: { type: :string, nullable: true },
        asset_id: UUID.merge(nullable: true),
        status: { type: :string, nullable: true },
        size_bytes: { type: :integer, nullable: true },
        url: { type: :string, format: :uri, nullable: true },
        message_id: UUID.merge(nullable: true),
        message_ids: { type: :array, items: UUID, nullable: true },
        room_id: UUID.merge(nullable: true),
        order_id: { type: :string, nullable: true },
        channel: { type: :string, nullable: true },
        thumbnail: { nullable: true, description: "Thumbnail preview payload or URL." }
      ),
      response_status: object(
        required: %i[code success message],
        code: { type: :integer, example: 200 },
        success: { type: :boolean, example: true },
        message: { type: :string }
      ),
      user_resource: json_api_resource(:user, ref(:user)),
      asset_resource: json_api_resource(:asset, ref(:asset)),
      message_resource: json_api_resource(:message, ref(:message)),
      user_response: object(
        required: %i[status data],
        status: ref(:response_status),
        data: ref(:user_resource)
      ),
      current_user_response: object(
        required: %i[status data],
        status: ref(:response_status),
        data: ref(:user_resource)
      ),
      auth_session_response: object(
        required: [ :status ],
        status: ref(:response_status),
        data: { nullable: true, oneOf: [ ref(:user_resource) ] },
        meta: object(
          token: { type: :string, description: "JWT bearer authentication token.", nullable: true },
          otp_sent: { type: :boolean, description: "Indicates confirmation code/email was queued.", nullable: true },
          password_required: { type: :boolean, description: "Indicates Google OAuth signup requires a password.", nullable: true },
          challenge_token: { type: :string, description: "One-time challenge token for completing registration.", nullable: true }
        )
      ),
      asset_operation_response: object(
        required: %i[status data meta],
        status: ref(:response_status),
        data: ref(:asset_resource),
        meta: object(
          required: %i[operation_id operation_type operation_status link],
          operation_id: { type: :string },
          operation_type: { type: :string, enum: NotificationConstants::OperationType::ALL },
          operation_status: { type: :string, enum: NotificationConstants::OperationStatus::ALL },
          link: { type: :string }
        )
      ),
      asset_upload_response: object(
        required: %i[status data meta],
        status: ref(:response_status),
        data: ref(:asset_resource),
        meta: object(
          required: [ :storage_details ],
          storage_details: object(
            required: %i[storage_key bytes format],
            storage_key: { type: :string },
            bytes: { type: :integer },
            format: { type: :string }
          )
        )
      ),
      direct_upload_part_url: object(
        required: %i[part_number url],
        part_number: { type: :integer },
        url: { type: :string, format: :uri }
      ),
      direct_upload_init_response: object(
        required: %i[status data],
        status: ref(:response_status),
        data: object(
          required: %i[asset upload],
          asset: ref(:asset),
          upload: object(
            required: %i[strategy storage_key part_size total_parts parts expires_at],
            strategy: { type: :string, enum: [ MediaConstants::DirectUpload::STRATEGY_SINGLE, MediaConstants::DirectUpload::STRATEGY_MULTIPART ] },
            upload_id: { type: :string, nullable: true },
            storage_key: { type: :string },
            content_type: { type: :string, nullable: true },
            part_size: { type: :integer },
            total_parts: { type: :integer },
            parts: { type: :array, items: ref(:direct_upload_part_url) },
            expires_at: DATE_TIME
          )
        )
      ),
      direct_upload_parts_response: object(
        required: %i[status data],
        status: ref(:response_status),
        data: object(
          required: %i[asset_id parts expires_at],
          asset_id: UUID,
          parts: { type: :array, items: ref(:direct_upload_part_url) },
          expires_at: DATE_TIME
        )
      ),
      asset_playback_response: object(
        required: %i[status data],
        status: ref(:response_status),
        data: object(
          required: %i[asset_id delivery media],
          asset_id: UUID,
          delivery: object(
            required: %i[type url expires_at],
            type: { type: :string, enum: [ MediaConstants::Playback::DELIVERY_TYPE_PROGRESSIVE ] },
            url: { type: :string, format: :uri },
            expires_at: DATE_TIME
          ),
          media: object(
            required: %i[content_type format size_bytes duration_secs thumbnail subtitles],
            content_type: { type: :string },
            format: { type: :string, nullable: true },
            size_bytes: { type: :integer, nullable: true },
            duration_secs: { type: :number, nullable: true },
            thumbnail: { nullable: true, oneOf: [ ref(:asset) ] },
            subtitles: {
              type: :array,
              items: ref(:asset)
            }
          )
        )
      ),
      ai_chat_response: object(
        required: %i[status data meta],
        status: ref(:response_status),
        data: ref(:message_resource),
        meta: object(
          required: %i[room_id messages],
          room_id: UUID,
          messages: {
            type: :array,
            items: ref(:message_resource),
            description: "List of messages created in the room."
          },
          status: { type: :string, enum: NotificationConstants::OperationStatus::ALL, nullable: true },
          operation_id: { type: :string, nullable: true },
          operation_type: { type: :string, enum: NotificationConstants::OperationType::ALL, nullable: true },
          link: { type: :string, nullable: true },
          job_id: { type: :string, nullable: true }
        )
      ),
      payment_verify_data: object(
        required: %i[verified product_id provider],
        verified: { type: :boolean, example: true },
        product_id: UUID,
        provider: { type: :string, enum: PaymentConstants::Provider::IN_APP },
        purchase_id: UUID.merge(nullable: true),
        subscription_id: UUID.merge(nullable: true),
        access_id: UUID.merge(nullable: true),
        expires_at: DATE_TIME
      ),
      payment_verify_response: object(
        required: %i[status data],
        status: ref(:response_status),
        data: ref(:payment_verify_data)
      ),
      response: object(
        required: [ :status ],
        status: ref(:response_status),
        data: { nullable: true },
        meta: object(
          pagination: ref(:pagination),
          token: { type: :string, nullable: true },
          cooldown_remaining: { type: :integer, nullable: true },
          remaining_attempts: { type: :integer, nullable: true },
          otp_sent: { type: :boolean, nullable: true },
          password_required: { type: :boolean, nullable: true },
          challenge_token: { type: :string, nullable: true },
          storage_details: object(
            storage_key: { type: :string },
            bytes: { type: :integer },
            format: { type: :string }
          )
        )
      ),
      error_response: object(
        required: [ :status ],
        status: object(
          required: %i[code success message],
          code: { type: :integer, example: 422 },
          success: { type: :boolean, example: false },
          message: { type: :string },
          error: { type: :string }
        ),
        data: { nullable: true },
        meta: object(
          remaining_attempts: { type: :integer, nullable: true },
          cooldown_remaining: { type: :integer, nullable: true }
        )
      ),
      pagination: object(
        current_page: { type: :integer },
        total_pages: { type: :integer },
        total_count: { type: :integer },
        limit: { type: :integer },
        next_page: { type: :integer, nullable: true },
        prev_page: { type: :integer, nullable: true }
      ),
      user: object(
        required: %i[id email username provider created_at updated_at],
        id: UUID,
        email: { type: :string, format: :email },
        username: { type: :string },
        name: { type: :string, nullable: true },
        provider: { type: :string, enum: %w[email google] },
        confirmed: { type: :boolean },
        confirmed_at: DATE_TIME,
        avatar_url: { type: :string, format: :uri, nullable: true },
        avatar_asset_id: UUID.merge(nullable: true),
        iam: object(
          is_admin: { type: :boolean },
          is_super_admin: { type: :boolean },
          roles: { type: :array, items: { type: :object } },
          admin_roles: { type: :array, items: { type: :object } },
          non_admin_roles: { type: :array, items: { type: :object } },
          permissions: { type: :array, items: { type: :object } },
          admin_permissions: { type: :array, items: { type: :object } },
          non_admin_permissions: { type: :array, items: { type: :object } }
        ),
        accesses: {
          type: :array,
          items: ref(:access)
        },
        created_at: DATE_TIME,
        updated_at: DATE_TIME,
        discarded_at: { type: :string, format: :"date-time", nullable: true },
        undiscarded_at: { type: :string, format: :"date-time", nullable: true }
      ),
      role: object(
        id: UUID,
        name: { type: :string },
        description: { type: :string, nullable: true },
        system: { type: :boolean },
        permissions: { type: :object, additionalProperties: { type: :array, items: { type: :string } } },
        permission_ids: { type: :array, items: UUID },
        user_count: { type: :integer },
        created_at: DATE_TIME,
        updated_at: DATE_TIME
      ),
      permission: object(
        id: UUID,
        name: { type: :string },
        action: { type: :string },
        resource: { type: :string },
        created_at: DATE_TIME,
        updated_at: DATE_TIME
      ),
      product: object(
        id: UUID,
        code: { type: :string, nullable: true },
        name: { type: :string },
        description: { type: :string, nullable: true },
        unit_amount: { type: :integer, description: "Minor currency units" },
        price: { type: :string },
        currency: { type: :string, example: "usd" },
        interval: { type: :string, nullable: true, enum: PaymentConstants::BillingInterval::ALL },
        period_label: { type: :string },
        recurring: { type: :boolean },
        free: { type: :boolean },
        active: { type: :boolean },
        consumable: { type: :boolean },
        stripe_product_id: { type: :string, nullable: true },
        stripe_price_id: { type: :string, nullable: true },
        google_play_product_id: { type: :string, nullable: true },
        app_store_product_id: { type: :string, nullable: true },
        in_app: { type: :boolean },
        supported_providers: { type: :array, items: { type: :string } },
        thumbnail_url: { type: :string, format: :uri, nullable: true },
        thumbnail_asset_id: UUID.merge(nullable: true),
        created_at: DATE_TIME,
        updated_at: DATE_TIME,
        discarded_at: { type: :string, format: :"date-time", nullable: true },
        undiscarded_at: { type: :string, format: :"date-time", nullable: true }
      ),
      subscription: object(
        required: %i[
          id user_id product_id provider provider_subscription_id
          status currency unit_amount quantity interval interval_count
          current_period_start current_period_end started_at cancel_at_period_end
          active canceled past_due ended expired scheduled_for_cancellation
          cancelable renewing created_at updated_at
        ],
        id: UUID,
        user_id: UUID,
        product_id: UUID,
        provider: { type: :string },
        provider_label: { type: :string, nullable: true },
        provider_subscription_id: { type: :string },
        provider_customer_id: { type: :string, nullable: true },
        provider_subscription_item_id: { type: :string, nullable: true },
        provider_price_id: { type: :string, nullable: true },
        status: { type: :string, enum: PaymentConstants::SubscriptionStatus::ALL },
        currency: { type: :string, pattern: "^[a-z]{3}$" },
        unit_amount: { type: :integer, minimum: 0, description: "Price amount in minor currency units" },
        quantity: { type: :integer, minimum: 1 },
        interval: { type: :string, enum: PaymentConstants::BillingInterval::ALL },
        interval_count: { type: :integer, minimum: 1 },
        payment_method_id: { type: :string, nullable: true },
        payment_method_type: { type: :string, nullable: true },
        current_period_start: DATE_TIME.merge(nullable: false),
        current_period_end: DATE_TIME.merge(nullable: false),
        started_at: DATE_TIME.merge(nullable: false),
        cancel_at_period_end: { type: :boolean },
        canceled_at: DATE_TIME.merge(nullable: true),
        cancel_at: DATE_TIME.merge(nullable: true),
        ended_at: DATE_TIME.merge(nullable: true),
        active: { type: :boolean },
        canceled: { type: :boolean },
        past_due: { type: :boolean },
        ended: { type: :boolean },
        expired: { type: :boolean },
        scheduled_for_cancellation: { type: :boolean },
        cancelable: { type: :boolean },
        renewing: { type: :boolean },
        days_until_renewal: { type: :integer, nullable: true },
        days_until_period_end: { type: :integer, nullable: true },
        payment_method_display: { type: :string, nullable: true },
        card_last4: { type: :string, nullable: true },
        card_brand: { type: :string, nullable: true },
        card_funding: { type: :string, nullable: true },
        masked_card_number: { type: :string, nullable: true },
        product_name: { type: :string, nullable: true },
        product_code: { type: :string, nullable: true },
        price: { type: :string, nullable: true },
        period_label: { type: :string, nullable: true },
        created_at: DATE_TIME,
        updated_at: DATE_TIME
      ),
      purchase: object(
        required: %i[
          id user_id provider provider_payment_id status unit_amount currency
          amount_received amount_capturable paid pending failed requires_action
          created_at updated_at
        ],
        id: UUID,
        user_id: UUID,
        product_id: UUID.merge(nullable: true),
        provider: { type: :string },
        provider_label: { type: :string, nullable: true },
        provider_payment_id: { type: :string },
        provider_charge_id: { type: :string, nullable: true },
        provider_customer_id: { type: :string, nullable: true },
        status: { type: :string, enum: PaymentConstants::PurchaseStatus::ALL },
        payment_method_id: { type: :string, nullable: true },
        payment_method_type: { type: :string, nullable: true },
        unit_amount: { type: :integer, minimum: 1, description: "PaymentIntent amount in minor currency units" },
        price: { type: :string },
        currency: { type: :string, pattern: "^[a-z]{3}$" },
        client_secret: { type: :string, nullable: true },
        paid_at: DATE_TIME.merge(nullable: true),
        refunded_at: DATE_TIME.merge(nullable: true),
        canceled_at: DATE_TIME.merge(nullable: true),
        processing_at: DATE_TIME.merge(nullable: true),
        amount_received: { type: :integer, minimum: 0 },
        amount_capturable: { type: :integer, minimum: 0 },
        paid: { type: :boolean },
        pending: { type: :boolean },
        failed: { type: :boolean },
        requires_action: { type: :boolean },
        payment_method_display: { type: :string, nullable: true },
        card_last4: { type: :string, nullable: true },
        card_brand: { type: :string, nullable: true },
        card_funding: { type: :string, nullable: true },
        masked_card_number: { type: :string, nullable: true },
        product_name: { type: :string, nullable: true },
        product_code: { type: :string, nullable: true },
        created_at: DATE_TIME,
        updated_at: DATE_TIME
      ),
      access: object(
        id: UUID,
        product_id: UUID,
        product_code: { type: :string, nullable: true },
        product_name: { type: :string, nullable: true },
        user_id: UUID,
        user_email: { type: :string, format: :email, nullable: true },
        username: { type: :string, nullable: true },
        user_name: { type: :string, nullable: true },
        status: { type: :string },
        granted_at: DATE_TIME,
        expires_at: DATE_TIME,
        revoked_at: DATE_TIME,
        remaining_days: { type: :integer, nullable: true },
        active: { type: :boolean },
        created_at: DATE_TIME,
        updated_at: DATE_TIME
      ),
      asset: object(
        required: %i[id name url type source status],
        id: UUID,
        name: { type: :string },
        title: { type: :string, nullable: true },
        description: { type: :string, nullable: true },
        url: { type: :string, format: :uri },
        type: { type: :string, enum: AssetConstants::AssetType::ALL },
        format: { type: :string, enum: AssetConstants::AssetFormat::ALL, nullable: true },
        extension: { type: :string, nullable: true },
        size_bytes: { type: :integer, nullable: true },
        duration_secs: { type: :integer, nullable: true },
        source: { type: :string, enum: [ AssetConstants::AssetSource::UPLOAD, AssetConstants::AssetSource::GOOGLE ] },
        status: { type: :string, enum: MediaConstants::Status::ALL },
        metadata: ref(:asset_metadata),
        assetable_type: { type: :string, nullable: true, description: "Polymorphic owner model, e.g. chat_message or user." },
        assetable_id: UUID.merge(nullable: true),
        parent_asset_id: UUID.merge(nullable: true),
        children: {
          type: :object,
          properties: {
            thumbnail: {
              type: :object,
              nullable: true,
              properties: {
                id: UUID,
                name: { type: :string },
                title: { type: :string, nullable: true },
                description: { type: :string, nullable: true },
                metadata: ref(:asset_metadata),
                url: { type: :string, format: :uri },
                type: { type: :string, enum: AssetConstants::AssetType::ALL },
                format: { type: :string, enum: AssetConstants::AssetFormat::ALL, nullable: true },
                extension: { type: :string, nullable: true },
                status: { type: :string, enum: MediaConstants::Status::ALL },
                size_bytes: { type: :integer, nullable: true },
                duration_secs: { type: :integer, nullable: true },
                parent_asset_id: UUID.merge(nullable: true),
                created_at: DATE_TIME,
                updated_at: DATE_TIME
              }
            },
            subtitles: {
              type: :array,
              items: {
                type: :object,
                properties: {
                  id: UUID,
                  name: { type: :string },
                  title: { type: :string, nullable: true },
                  description: { type: :string, nullable: true },
                  metadata: ref(:asset_metadata),
                  url: { type: :string, format: :uri },
                  type: { type: :string, enum: AssetConstants::AssetType::ALL },
                  format: { type: :string, enum: AssetConstants::AssetFormat::ALL, nullable: true },
                  extension: { type: :string, nullable: true },
                  status: { type: :string, enum: MediaConstants::Status::ALL },
                  size_bytes: { type: :integer, nullable: true },
                  duration_secs: { type: :integer, nullable: true },
                  parent_asset_id: UUID.merge(nullable: true),
                  created_at: DATE_TIME,
                  updated_at: DATE_TIME
                }
              }
            }
          }
        },
        created_at: DATE_TIME,
        updated_at: DATE_TIME
      ),
      room: object(
        id: UUID,
        user_id: UUID,
        title: { type: :string },
        metadata: ref(:chat_room_metadata),
        message_count: { type: :integer },
        last_message: { type: :string, nullable: true },
        created_at: DATE_TIME,
        updated_at: DATE_TIME
      ),
      message: object(
        id: UUID,
        room_id: UUID,
        role: { type: :string, enum: AI_ROLES },
        content: { type: :string },
        metadata: ref(:ai_message_metadata),
        assets: {
          type: :array,
          description: "Assets linked to this message. Empty until async TTS completes.",
          items: ref(:asset)
        },
        created_at: DATE_TIME,
        updated_at: DATE_TIME
      ),
      setting: object(
        id: UUID,
        key: { type: :string, example: "ai.default_provider" },
        category: { type: :string, enum: SettingConstants::Category::ALL },
        label: { type: :string, example: "Default AI Provider" },
        description: { type: :string },
        value_type: { type: :string, enum: SettingConstants::ValueType::ALL },
        value: { type: :string },
        default_value: { type: :string },
        allowed_values: { type: :array, items: { type: :string } },
        is_public: { type: :boolean },
        typed_value: { type: :string, nullable: true },
        customized: { type: :boolean },
        created_at: DATE_TIME,
        updated_at: DATE_TIME
      )
    }.freeze

    COMMON_HEADERS = [
      {
        name: "X-Locale", in: :header, required: false,
        description: "Response language. Accepts en or my; Accept-Language is also supported.",
        schema: { type: :string, enum: %w[en my] }
      },
      {
        name: "X-Platform", in: :header, required: false,
        description: "Active-session namespace.",
        schema: { type: :string, enum: %w[web mobile], default: "web" }
      }
    ].freeze

    PATHS = begin
      paths = {
        "/peek" => {
          get: operation(
            tags: "Authentication", summary: "Check whether an email account exists",
            security: nil, parameters: [ query_parameter(:email, required: true, format: :email) ],
            errors: [ 400 ]
          )
        },
        "/signup" => {
          post: operation(tags: "Authentication", summary: "Create an email account", success: 201,
                          security: nil, body: ref(:signup_request), errors: [ 400, 422 ],
                          success_schema: ref(:user_response)),
          delete: operation(tags: "Authentication", summary: "Delete the current account", errors: [ 401 ])
        },
        "/signin" => {
          post: operation(tags: "Authentication", summary: "Sign in with email or username",
                          security: nil, body: ref(:signin_request), errors: [ 401, 403, 429 ],
                          success_schema: ref(:auth_session_response))
        },
        "/signout" => {
          delete: operation(tags: "Authentication", summary: "Sign out the active platform session", errors: [ 401 ])
        },
        "/signin/token" => {
          post: operation(tags: "Authentication", summary: "Exchange a one-time account token for a JWT",
                          security: nil, body: ref(:token_signin_request), errors: [ 401, 403 ],
                          success_schema: ref(:auth_session_response))
        },
        "/signin/google" => {
          post: operation(tags: "Authentication", summary: "Start Google sign-in",
                          security: nil, body: ref(:google_signin_request), errors: [ 401, 403 ],
                          success_schema: ref(:auth_session_response))
        },
        "/signin/google/complete" => {
          post: operation(
            tags: "Authentication", summary: "Complete Google registration with a passcode", security: nil,
            body: ref(:google_registration_request),
            errors: [ 401, 403, 422 ],
            success_schema: ref(:auth_session_response)
          )
        },
        "/confirmation" => {
          get: operation(
            tags: "Authentication", summary: "Confirm an email link and redirect to the web client", security: nil,
            parameters: [ query_parameter(:confirmation_token, required: true) ], errors: [], success: 302
          )
        },
        "/confirmation/send_code" => {
          post: operation(tags: "Authentication", summary: "Send a new email confirmation code", security: nil,
                          body: ref(:confirmation_code_request), errors: [ 404, 422 ])
        },
        "/confirmation/confirm_code" => {
          post: operation(
            tags: "Authentication", summary: "Confirm an account using its email code", security: nil,
            body: ref(:confirmation_verify_request), errors: [ 422 ],
            success_schema: ref(:auth_session_response)
          )
        },
        "/password/forgot" => {
          post: operation(tags: "Authentication", summary: "Request a password reset email", security: nil,
                          body: ref(:forgot_password_request), errors: [ 404 ])
        },
        "/password/reset" => {
          put: operation(
            tags: "Authentication", summary: "Reset a password using a reset token", security: nil,
            body: ref(:reset_password_request), errors: [ 422 ]
          )
        },
        "/webhooks/stripe" => {
          post: operation(
            tags: "Webhooks", summary: "Receive, persist, and queue a Stripe webhook", security: nil,
            body: { type: :object, additionalProperties: true },
            parameters: [ { name: "Stripe-Signature", in: :header, required: true, schema: { type: :string } } ],
            errors: [ 400, 500, 503 ]
          )
        },
        "/webhooks/app_store" => {
          post: operation(
            tags: "Webhooks", summary: "Receive, verify JWS, persist, and queue an Apple App Store Server Notification V2 webhook", security: nil,
            body: { type: :object, additionalProperties: true },
            errors: [ 400, 500, 503 ]
          )
        },
        "/webhooks/google_play" => {
          post: operation(
            tags: "Webhooks", summary: "Receive, verify OIDC JWT, persist, and queue a Google Play RTDN Pub/Sub webhook", security: nil,
            body: { type: :object, additionalProperties: true },
            parameters: [ { name: "Authorization", in: :header, required: true, schema: { type: :string } } ],
            errors: [ 400, 500, 503 ]
          )
        },
        "/v1/client/versions/current" => {
          get: operation(
            tags: "Versions",
            summary: "Check the latest live app version and whether the client should update",
            description: "Public splash check. Query version (semver) drives update_required, must_update, and skip_premium. Missing or invalid JWT still returns 200. A valid JWT requires read_versions. Install tracking is POST /v1/client/versions/user-version.",
            security: nil,
            parameters: [
              query_parameter(:version, description: "Client marketing semver x.y.z"),
              query_parameter(:build_number, type: :integer, description: "Client platform build number")
            ],
            errors: []
          )
        },
        "/v1/client/versions/user-version" => {
          post: operation(
            tags: "Versions",
            summary: "Record the current user's version for this platform",
            description: "Authenticated upsert of Client::UserVersion for the current user and X-Platform. Requires create_user_versions. version is required marketing semver; build_number is optional.",
            body: ref(:user_version_request),
            success: 201,
            errors: [ 401, 403, 422 ]
          )
        },
        "/v1/admin/client/versions" => {
          get: operation(
            tags: "Admin / Versions",
            summary: "List versions for the admin client",
            description: "Super-admin only.",
            parameters: [
              query_parameter(:status, enum: VersionConstants::Status::ALL),
              query_parameter(:page, type: :integer),
              query_parameter(:limit, type: :integer),
              query_parameter(:sort_by, type: :string),
              query_parameter(:sort_order, enum: SortConstants::Order::ALL),
              query_parameter(:discarded, type: :boolean)
            ],
            errors: [ 401, 403 ]
          ),
          post: operation(
            tags: "Admin / Versions",
            summary: "Create a version",
            description: "Super-admin only.",
            success: 201,
            body: ref(:admin_version_request),
            errors: [ 401, 403, 422 ]
          )
        },
        "/v1/admin/client/versions/{id}" => {
          get: operation(
            tags: "Admin / Versions",
            summary: "Get a version",
            description: "Super-admin only.",
            parameters: [ path_parameter(:id) ],
            errors: [ 401, 403, 404 ]
          ),
          put: operation(
            tags: "Admin / Versions",
            summary: "Update a version",
            description: "Super-admin only.",
            parameters: [ path_parameter(:id) ],
            body: ref(:admin_version_request),
            errors: [ 401, 403, 404, 422 ]
          )
        },
        "/v1/admin/client/versions/{id}/discard" => {
          post: operation(
            tags: "Admin / Versions",
            summary: "Discard a version",
            description: "Super-admin only.",
            parameters: [ path_parameter(:id) ],
            errors: [ 401, 403, 404 ]
          )
        },
        "/v1/admin/client/versions/{id}/undiscard" => {
          post: operation(
            tags: "Admin / Versions",
            summary: "Restore a discarded version",
            description: "Super-admin only.",
            parameters: [ path_parameter(:id) ],
            errors: [ 401, 403, 404 ]
          )
        },
        "/v1/admin/client/versions/{id}/user_versions" => {
          get: operation(
            tags: "Admin / Versions",
            summary: "List current user versions for a version",
            description: "Super-admin only.",
            parameters: [
              path_parameter(:id),
              query_parameter(:page, type: :integer),
              query_parameter(:limit, type: :integer),
              query_parameter(:sort_by, type: :string),
              query_parameter(:sort_order, enum: SortConstants::Order::ALL)
            ],
            errors: [ 401, 403, 404 ]
          )
        },
        "/v1/admin/client/versions/user_versions" => {
          get: operation(
            tags: "Admin / User Versions",
            summary: "List current user versions",
            description: "Super-admin only. All current user+platform snapshots under the versions admin namespace.",
            parameters: [
              query_parameter(:platform, enum: AuthConstants::Platform::ALL),
              query_parameter(:page, type: :integer),
              query_parameter(:limit, type: :integer),
              query_parameter(:sort_by, type: :string),
              query_parameter(:sort_order, enum: SortConstants::Order::ALL)
            ],
            errors: [ 401, 403 ]
          )
        },
        "/v1/users/me" => {
          get: operation(tags: "Users", summary: "Get the current user", errors: [ 401 ],
                         success_schema: ref(:current_user_response)),
          put: operation(
            tags: "Users",
            summary: "Update the current user's name and username",
            body: ref(:current_user_update_request),
            errors: [ 401, 422 ],
            success_schema: ref(:current_user_response)
          ),
          delete: operation(
            tags: "Users",
            summary: "Delete (soft-delete / discard) the current user account and invalidate active sessions",
            errors: [ 401, 422 ],
            success_schema: ref(:current_user_response)
          )
        }
      }

      paths["/v1/admin/users"] = {
        get: operation(tags: "Admin / Users", summary: "List users for the admin client",
                       parameters: [
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer, minimum: 1),
                         query_parameter(:search, type: :string),
                         query_parameter(:sort_by, type: :string),
                         query_parameter(:sort_order, enum: SortConstants::Order::ALL),
                         query_parameter(:discarded, type: :boolean)
                       ], errors: [ 401, 403 ]),
        post: operation(tags: "Admin / Users", summary: "Create an admin-managed user", success: 201,
                        body: ref(:admin_user_request), errors: [ 401, 403, 422 ])
      }
      paths["/v1/admin/users/{id}"] = {
        get: operation(tags: "Admin / Users", summary: "Get an admin-managed user",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        patch: operation(tags: "Admin / Users", summary: "Update an admin-managed user",
                         parameters: [ path_parameter(:id) ], body: ref(:admin_user_request),
                         errors: [ 401, 403, 404, 422 ])
      }
      %w[discard undiscard].each do |action|
        paths["/v1/admin/users/{id}/#{action}"] = {
          post: operation(tags: "Admin / Users", summary: "#{action.capitalize} an admin-managed user",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
        }
      end
      paths["/v1/admin/iam/roles"] = {
        get: operation(tags: "Admin / IAM Roles", summary: "List roles for the admin client",
                       parameters: [
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer, minimum: 1),
                         query_parameter(:sort_by, type: :string),
                         query_parameter(:sort_order, enum: SortConstants::Order::ALL),
                         query_parameter(:discarded, type: :boolean)
                       ], errors: [ 401, 403 ]),
        post: operation(tags: "Admin / IAM Roles", summary: "Create an admin-managed role", success: 201,
                        body: ref(:role_request), errors: [ 401, 403, 422 ])
      }
      paths["/v1/admin/iam/permissions"] = {
        get: operation(tags: "Admin / IAM Permissions", summary: "List permissions for the admin client",
                       parameters: [
                         query_parameter(:limit, type: :integer, minimum: 1),
                         query_parameter(:discarded, type: :boolean)
                       ], errors: [ 401, 403 ]),
        post: operation(tags: "Admin / IAM Permissions", summary: "Create an admin-managed permission", success: 201,
                        body: ref(:permission_request), errors: [ 401, 403, 422 ])
      }
      paths["/v1/admin/iam/roles/{id}"] = {
        get: operation(tags: "Admin / IAM Roles", summary: "Get an admin-managed role",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        patch: operation(tags: "Admin / IAM Roles", summary: "Update an admin-managed role",
                         parameters: [ path_parameter(:id) ], body: ref(:role_request),
                         errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / IAM Roles", summary: "Delete an admin-managed role",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
      }
      %w[discard undiscard].each do |action|
        paths["/v1/admin/iam/roles/{id}/#{action}"] = {
          post: operation(tags: "Admin / IAM Roles", summary: "#{action.capitalize} an admin-managed role",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
        }
      end
      paths["/v1/admin/iam/permissions/{id}"] = {
        get: operation(tags: "Admin / IAM Permissions", summary: "Get an admin-managed permission",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        patch: operation(tags: "Admin / IAM Permissions", summary: "Update an admin-managed permission",
                         parameters: [ path_parameter(:id) ], body: ref(:permission_request),
                         errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / IAM Permissions", summary: "Delete an admin-managed permission",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
      }
      %w[discard undiscard].each do |action|
        paths["/v1/admin/iam/permissions/{id}/#{action}"] = {
          post: operation(tags: "Admin / IAM Permissions", summary: "#{action.capitalize} an admin-managed permission",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
        }
      end
      paths["/v1/admin/chat/rooms"] = {
        get: operation(tags: "Admin / Chat Rooms", summary: "List chat rooms for the admin client",
                       parameters: [
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer, minimum: 1),
                         query_parameter(:user_id, type: :string, format: :uuid),
                         query_parameter(:discarded, type: :boolean),
                         query_parameter(:sort_by, type: :string),
                         query_parameter(:sort_order, enum: SortConstants::Order::ALL)
                       ], errors: [ 401, 403 ])
      }
      paths["/v1/admin/chat/rooms/{id}"] = {
        get: operation(tags: "Admin / Chat Rooms", summary: "Get an admin chat room",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        patch: operation(tags: "Admin / Chat Rooms", summary: "Update an admin chat room",
                         parameters: [ path_parameter(:id) ], body: ref(:admin_chat_room_request),
                         errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / Chat Rooms", summary: "Delete an admin chat room",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      paths["/v1/admin/chat/messages"] = {
        get: operation(tags: "Admin / Chat Messages", summary: "List chat messages for the admin client",
                       parameters: [
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer, minimum: 1),
                         query_parameter(:room_id, type: :string, format: :uuid),
                         query_parameter(:user_id, type: :string, format: :uuid),
                         query_parameter(:role, type: :string),
                         query_parameter(:discarded, type: :boolean),
                         query_parameter(:sort_by, type: :string),
                         query_parameter(:sort_order, enum: SortConstants::Order::ALL)
                       ], errors: [ 401, 403 ])
      }
      paths["/v1/admin/chat/messages/{id}"] = {
        get: operation(tags: "Admin / Chat Messages", summary: "Get an admin chat message",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        patch: operation(tags: "Admin / Chat Messages", summary: "Update an admin chat message",
                         parameters: [ path_parameter(:id) ], body: ref(:admin_chat_message_request),
                         errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / Chat Messages", summary: "Delete an admin chat message",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      [ [ "rooms", "room" ], [ "messages", "message" ] ].each do |collection, resource|
        %w[discard undiscard].each do |action|
          paths["/v1/admin/chat/#{collection}/{id}/#{action}"] = {
            post: operation(tags: "Admin / Chat #{collection.capitalize}", summary: "#{action.capitalize} an admin chat #{resource}",
                            parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
          }
        end
      end
      paths["/v1/admin/payment/products"] = {
        get: operation(tags: "Admin / Payment Products", summary: "List products for the admin client",
                       parameters: [
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer, minimum: 1),
                         query_parameter(:search, type: :string),
                         query_parameter(:provider, type: :string, description: "Filter by provider or comma-separated list (stripe, google_play, app_store)"),
                         query_parameter(:discarded, type: :boolean),
                         query_parameter(:sort_by, type: :string),
                         query_parameter(:sort_order, enum: SortConstants::Order::ALL)
                       ], errors: [ 401, 403 ]),
        post: operation(tags: "Admin / Payment Products", summary: "Create a product across Stripe and/or in-app stores", success: 201,
                        body: ref(:admin_product_request), errors: [ 401, 403, 422 ])
      }
      paths["/v1/admin/payment/products/{id}"] = {
        get: operation(tags: "Admin / Payment Products", summary: "Get a Stripe-backed product",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        patch: operation(tags: "Admin / Payment Products", summary: "Update a Stripe-backed product",
                         parameters: [ path_parameter(:id) ], body: ref(:admin_product_request),
                         errors: [ 401, 403, 404, 422 ])
      }
      paths["/v1/admin/payment/products/{id}/discard"] = {
        post: operation(tags: "Admin / Payment Products", summary: "Discard a Stripe-backed product",
                         parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
      }
      paths["/v1/admin/payment/products/{id}/undiscard"] = {
        post: operation(tags: "Admin / Payment Products", summary: "Restore a discarded Stripe-backed product",
                         parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
      }
      paths["/v1/admin/accesses"] = {
        get: operation(
          tags: "Admin / Accesses", summary: "List and filter user entitlements",
          parameters: [
            query_parameter(:page, type: :integer),
            query_parameter(:limit, type: :integer, minimum: 1),
            query_parameter(:status, enum: AccessConstants::AccessStatus::ALL + [ "expiring_soon" ]),
            query_parameter(:product_id, type: :string),
            query_parameter(:user_id, type: :string),
            query_parameter(:search, type: :string),
            query_parameter(:sort_by, type: :string),
            query_parameter(:sort_order, enum: SortConstants::Order::ALL)
          ],
          errors: [ 401, 403 ]
        ),
        post: operation(
          tags: "Admin / Accesses", summary: "Grant an entitlement to a user",
          body: ref(:admin_access_request), success: 201, errors: [ 401, 403, 404, 422 ]
        )
      }
      paths["/v1/admin/accesses/{id}"] = {
        get: operation(tags: "Admin / Accesses", summary: "Get entitlement details",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        patch: operation(tags: "Admin / Accesses", summary: "Extend or update entitlement",
                         parameters: [ path_parameter(:id) ], body: ref(:admin_access_update_request),
                         errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / Accesses", summary: "Revoke an entitlement",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      paths["/v1/iam/permissions/me"] = {
        get: operation(tags: "IAM Permissions", summary: "List current user's permissions",
                       parameters: [
                         query_parameter(:page, type: :integer, minimum: 1, description: "Page number"),
                         query_parameter(:limit, type: :integer, minimum: 1, description: "Page size")
                       ], errors: [ 401, 403 ])
      }
      paths["/v1/iam/roles/me"] = {
        get: operation(tags: "IAM Roles", summary: "List current user's roles",
                       parameters: [
                         query_parameter(:page, type: :integer, minimum: 1, description: "Page number"),
                         query_parameter(:limit, type: :integer, minimum: 1, description: "Page size")
                       ], errors: [ 401, 403 ])
      }

      paths["/v1/admin/iam/users/{user_id}/roles"] = {
        get: operation(tags: "Admin / IAM User Roles", summary: "List a user's roles",
                       parameters: [ path_parameter(:user_id) ], errors: [ 401, 403, 404 ]),
        post: operation(
          tags: "Admin / IAM User Roles", summary: "Assign a role to a user",
          parameters: [ path_parameter(:user_id) ],
          body: ref(:user_role_request), errors: [ 401, 403, 404, 422 ]
        )
      }
      paths["/v1/admin/iam/users/{user_id}/roles/{role_id}"] = {
        delete: operation(tags: "Admin / IAM User Roles", summary: "Remove a role from a user",
                          parameters: [ path_parameter(:user_id), path_parameter(:role_id, "Role ID") ],
                          errors: [ 401, 403, 404, 422 ])
      }
      paths["/v1/admin/iam/roles/{role_id}/users"] = {
        get: operation(tags: "Admin / IAM User Roles", summary: "List users assigned to a role",
                       parameters: [ path_parameter(:role_id, "Role ID") ], errors: [ 401, 403, 404 ]),
        post: operation(
          tags: "Admin / IAM User Roles", summary: "Assign a user to a role",
          parameters: [ path_parameter(:role_id, "Role ID") ],
          body: ref(:role_user_request), errors: [ 401, 403, 404, 422 ]
        )
      }
      paths["/v1/admin/iam/roles/{role_id}/users/{user_id}"] = {
        delete: operation(tags: "Admin / IAM User Roles", summary: "Remove a user from a role",
                          parameters: [ path_parameter(:role_id, "Role ID"), path_parameter(:user_id) ],
                          errors: [ 401, 403, 404, 422 ])
      }

      log_filters = %i[severity platform environment discarded unresolved resolved storage_issues].map do |name|
        query_parameter(name, type: name.in?(%i[discarded unresolved resolved storage_issues]) ? :boolean : :string)
      end
      paths["/v1/client/logs"] = {
        get: operation(tags: "Client Logs", summary: "List and filter client error reports",
                       parameters: log_filters + [
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer, minimum: 1),
                         query_parameter(:sort_by, type: :string),
                         query_parameter(:sort_order, enum: SortConstants::Order::ALL)
                       ],
                       errors: [ 401, 403 ]),
        post: operation(tags: "Client Logs", summary: "Report or increment a client error", success: 201,
                        security: nil, body: ref(:client_log_request), errors: [ 422 ])
      }
      paths["/v1/client/logs/{id}"] = {
        get: operation(tags: "Client Logs", summary: "Get a client error report",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        delete: operation(tags: "Client Logs", summary: "Delete a client error report",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      %w[resolve unresolve].each do |action|
        paths["/v1/client/logs/{id}/#{action}"] = {
          put: operation(tags: "Client Logs", summary: "Mark a client error as #{action}d",
                         parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
        }
      end
      %w[discard undiscard].each do |action|
        paths["/v1/client/logs/{id}/#{action}"] = {
          post: operation(
            tags: "Client Logs",
            summary: action == "discard" ? "Move a client error to the recycle bin" : "Restore a discarded client error",
            parameters: [ path_parameter(:id) ],
            errors: [ 401, 403, 404 ]
          )
        }
      end

      paths["/v1/assets/uploads"] = {
        post: operation(tags: "Media", summary: "Upload and persist an asset",
                        description: "Stores the upload immediately. Compressible media and SVG-to-PNG conversion are processed asynchronously by the dedicated media queue. Upload limits are selected independently for video, audio, image, and other formats.",
                        success: 201,
                        body: ref(:asset_upload_request), errors: [ 401, 422, 500 ],
                        success_schema: ref(:asset_upload_response))
      }
      paths["/v1/assets/uploads"][:post][:requestBody] = {
        required: true,
        content: {
          "multipart/form-data" => {
            schema: ref(:asset_upload_request)
          }
        }
      }
      paths["/v1/assets/uploads/init"] = {
        post: operation(tags: "Media", summary: "Initialize a direct-to-storage presigned upload",
                        description: "Creates a pending Asset and returns short-lived presigned S3 PUT URL(s) for single or multipart direct upload.",
                        success: 201,
                        body: ref(:direct_upload_init_request), errors: [ 401, 422, 500, 501 ],
                        success_schema: ref(:direct_upload_init_response))
      }
      paths["/v1/assets/uploads/{id}/parts"] = {
        post: operation(tags: "Media", summary: "Presign additional parts for a pending direct upload",
                        parameters: [ path_parameter(:id) ],
                        body: ref(:direct_upload_parts_request), errors: [ 401, 404, 409, 422, 500 ],
                        success_schema: ref(:direct_upload_parts_response))
      }
      paths["/v1/assets/uploads/{id}/complete"] = {
        post: operation(tags: "Media", summary: "Complete a direct-to-storage upload",
                        parameters: [ path_parameter(:id) ],
                        body: ref(:direct_upload_complete_request), errors: [ 401, 404, 409, 422, 500 ],
                        success_schema: ref(:asset_upload_response))
      }
      paths["/v1/assets/uploads/{id}"] = {
        delete: operation(tags: "Media", summary: "Abort a pending direct-to-storage upload",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 404, 500 ])
      }
      paths["/v1/admin/notifications"] = {
        get: operation(
          tags: "Admin / Notifications",
          summary: "List notification templates",
          parameters: [
            query_parameter(:category), query_parameter(:search),
            query_parameter(:page, type: :integer), query_parameter(:limit, type: :integer)
          ],
          errors: [ 401, 403 ]
        ),
        post: operation(
          tags: "Admin / Notifications", summary: "Create a notification template", success: 201,
          body: ref(:notification_template_request), errors: [ 401, 403, 422 ]
        )
      }
      paths["/v1/admin/notifications/dispatch"] = {
        post: operation(
          tags: "Admin / Notifications",
          summary: "Queue an admin notification for selected users, selected roles, or all users",
          description: <<~DESCRIPTION.squish,
            Requires an authenticated user with the admin role and create_notifications permission. Only confirmed,
            active users are eligible. A users audience targets explicit users. A roles audience matches users holding
            any supplied role and de-duplicates users who hold multiple matching roles. The request queues fan-out and
            returns before channel delivery completes.
          DESCRIPTION
          success: 202,
          body: ref(:notification_request),
          errors: [ 401, 403, 422, 503 ]
        )
      }
      paths["/v1/admin/notifications/{id}"] = {
        get: operation(tags: "Admin / Notifications", summary: "Get a notification template",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        put: operation(tags: "Admin / Notifications", summary: "Update a notification template",
                       parameters: [ path_parameter(:id) ], body: ref(:notification_template_request),
                       errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / Notifications", summary: "Discard a notification template",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      paths["/v1/admin/notifications/{id}/undiscard"] = {
        post: operation(tags: "Admin / Notifications", summary: "Restore a discarded notification template",
                        parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
      }

      user_notification_filters = %i[status filter search client user_id].map { |name| query_parameter(name) }
      paths["/v1/admin/user_notifications"] = {
        get: operation(
          tags: "Admin / User Notifications",
          summary: "List and filter user notifications for admins",
          parameters: user_notification_filters + [
            query_parameter(:page, type: :integer),
            query_parameter(:limit, type: :integer),
            query_parameter(:discarded, type: :boolean),
            query_parameter(:sort_by, type: :string),
            query_parameter(:sort_order, enum: SortConstants::Order::ALL)
          ],
          errors: [ 401, 403 ]
        )
      }
      paths["/v1/admin/user_notifications/bin"] = {
        delete: operation(tags: "Admin / User Notifications", summary: "Permanently empty the user notifications recycle bin",
                          errors: [ 401, 403, 422 ])
      }
      %w[discard_batch undiscard_batch destroy_batch].each do |action|
        paths["/v1/admin/user_notifications/#{action}"] = {
          post: operation(tags: "Admin / User Notifications", summary: "#{action.humanize} user notifications",
                          body: ref(:id_batch_request), errors: [ 401, 403, 404, 422 ])
        }
      end
      paths["/v1/admin/user_notifications/{id}"] = {
        get: operation(tags: "Admin / User Notifications", summary: "Get user notification details",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        delete: operation(tags: "Admin / User Notifications", summary: "Permanently destroy a user notification",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      %w[discard undiscard].each do |action|
        paths["/v1/admin/user_notifications/{id}/#{action}"] = {
          post: operation(tags: "Admin / User Notifications", summary: "#{action.capitalize} a user notification",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
        }
      end

      paths["/v1/admin/analytics/overview"] = {
        get: operation(tags: "Admin / Analytics", summary: "Get admin analytics overview KPIs, time-series data, and breakdowns",
                       parameters: [
                         query_parameter(:period, enum: AnalyticsConstants::Period::ALL),
                         query_parameter(:start_date, type: :string),
                         query_parameter(:end_date, type: :string)
                       ], errors: [ 401, 403 ])
      }

      paths["/v1/payment/products"] = {
        get: operation(
          tags: "Payments",
          summary: "List active payment products",
          parameters: [
            query_parameter(:page, type: :integer),
            query_parameter(:limit, type: :integer, minimum: 1),
            query_parameter(:search, type: :string, description: "Filter by product name or description"),
            query_parameter(:recurring, type: :boolean, description: "Filter by recurring or one-time products"),
            query_parameter(:provider, type: :string, description: "Filter by provider or comma-separated list (stripe, google_play, app_store)")
          ],
          errors: [ 401 ]
        )
      }
      paths["/v1/payment/products/{id}"] = {
        get: operation(tags: "Payments", summary: "Get a payment product",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 404 ])
      }
      paths["/v1/payment/subscriptions"] = {
        get: operation(tags: "Payments", summary: "List the current user's subscriptions across all providers", errors: [ 401 ])
      }
      paths["/v1/payment/subscriptions/{id}"] = {
        get: operation(tags: "Payments", summary: "Get a subscription",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 404 ]),
        delete: operation(tags: "Payments", summary: "Hide an ended subscription",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 404, 422 ])
      }
      %w[cancel resume].each do |action|
        paths["/v1/payment/subscriptions/{id}/#{action}"] = {
          post: operation(tags: "Payments", summary: "#{action.capitalize} a subscription",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 404, 422 ])
        }
      end
      paths["/v1/payment/purchases"] = {
        get: operation(tags: "Payments", summary: "List the current user's purchases", errors: [ 401 ])
      }
      paths["/v1/payment/purchases/recent"] = {
        get: operation(tags: "Payments", summary: "List recent successful purchases", errors: [ 401 ])
      }
      paths["/v1/payment/purchases/{id}"] = {
        get: operation(tags: "Payments", summary: "Get a purchase",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 404 ])
      }
      paths["/v1/admin/payment/purchases"] = {
        get: operation(tags: "Admin / Payments", summary: "List all payment purchases",
                       parameters: [
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer),
                         query_parameter(:sort_by, type: :string),
                         query_parameter(:sort_order, type: :string),
                         query_parameter(:search, type: :string),
                         query_parameter(:status, type: :string),
                         query_parameter(:currency, type: :string),
                         query_parameter(:product_id, type: :string, format: :uuid),
                         query_parameter(:user_id, type: :string, format: :uuid)
                       ], errors: [ 401, 403 ])
      }
      paths["/v1/admin/payment/purchases/{id}"] = {
        get: operation(tags: "Admin / Payments", summary: "Get a payment purchase",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      paths["/v1/admin/payment/subscriptions"] = {
        get: operation(tags: "Admin / Payments", summary: "List all payment subscriptions",
                       parameters: [
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer),
                         query_parameter(:sort_by, type: :string),
                         query_parameter(:sort_order, type: :string),
                         query_parameter(:search, type: :string),
                         query_parameter(:status, type: :string),
                         query_parameter(:interval, type: :string),
                         query_parameter(:product_id, type: :string, format: :uuid),
                         query_parameter(:user_id, type: :string, format: :uuid),
                         query_parameter(:cancel_at_period_end, type: :boolean)
                       ], errors: [ 401, 403 ])
      }
      paths["/v1/admin/payment/subscriptions/{id}"] = {
        get: operation(tags: "Admin / Payments", summary: "Get a payment subscription",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      paths["/v1/payment/session"] = {
        post: operation(
          tags: "Payments",
          summary: "Create a Stripe Checkout session",
          description: "Creates a Stripe Checkout session (or grants instant access for free or 100%-discounted one-time products). Returns 422 if the user already holds an active or trialing recurring subscription on any provider, if iOS/Android platform IAP enforcement is enabled for paid products, or if the product is not enabled on Stripe.",
          body: ref(:checkout_session_request),
          errors: [ 401, 404, 422 ]
        )
      }
      paths["/v1/payment/session/{session_id}"] = {
        get: operation(tags: "Payments", summary: "Get a Checkout session status",
                       parameters: [ { name: :session_id, in: :path, required: true,
                                       schema: { type: :string, example: "cs_test_123" } } ],
                       errors: [ 401, 404 ])
      }
      paths["/v1/payment/verify"] = {
        post: operation(
          tags: "Payments", summary: "Verify in-app purchase and grant product access",
          body: ref(:payment_verify_request),
          success_schema: ref(:payment_verify_response),
          errors: [ 401, 404, 422 ]
        )
      }
      paths["/v1/payment/coupons/validate"] = {
        post: operation(
          tags: "Payments", summary: "Validate a coupon or promo code against a product",
          body: ref(:coupon_validate_request),
          errors: [ 401, 404, 422, 429 ]
        )
      }

      coupon_filters = [
        query_parameter(:coupon_type, enum: %w[percentage fixed]),
        query_parameter(:currency, enum: %w[usd mmk sgd]),
        query_parameter(:active, type: :boolean),
        query_parameter(:discarded, type: :boolean),
        query_parameter(:search, type: :string),
        query_parameter(:page, type: :integer),
        query_parameter(:limit, type: :integer),
        query_parameter(:sort_by, type: :string),
        query_parameter(:sort_order, enum: SortConstants::Order::ALL)
      ]
      paths["/v1/admin/payment/coupons"] = {
        get: operation(tags: "Admin / Coupons", summary: "List and filter coupons for admins",
                       parameters: coupon_filters, errors: [ 401, 403 ]),
        post: operation(tags: "Admin / Coupons", summary: "Create a discount coupon", success: 201,
                        body: ref(:admin_coupon_request), errors: [ 401, 403, 422 ])
      }
      paths["/v1/admin/payment/coupons/batch"] = {
        post: operation(tags: "Admin / Coupons", summary: "Bulk generate promo coupons", success: 201,
                        body: ref(:admin_coupon_batch_request), errors: [ 401, 403, 422 ])
      }
      paths["/v1/admin/payment/coupons/bin"] = {
        delete: operation(tags: "Admin / Coupons", summary: "Permanently empty the coupon recycle bin",
                          errors: [ 401, 403, 422 ])
      }
      %w[discard_batch undiscard_batch destroy_batch].each do |action|
        paths["/v1/admin/payment/coupons/#{action}"] = {
          post: operation(tags: "Admin / Coupons", summary: "#{action.humanize} coupons",
                          body: ref(:id_batch_request), errors: [ 401, 403, 404, 422 ])
        }
      end
      paths["/v1/admin/payment/coupons/{id}"] = {
        get: operation(tags: "Admin / Coupons", summary: "Get coupon details",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        patch: operation(tags: "Admin / Coupons", summary: "Update coupon details",
                         parameters: [ path_parameter(:id) ], body: ref(:admin_coupon_update_request),
                         errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / Coupons", summary: "Permanently destroy a coupon",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      %w[discard undiscard].each do |action|
        paths["/v1/admin/payment/coupons/{id}/#{action}"] = {
          post: operation(tags: "Admin / Coupons", summary: "#{action.capitalize} a coupon",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
        }
      end
      paths["/v1/admin/payment/coupons/{id}/redemptions"] = {
        get: operation(tags: "Admin / Coupons", summary: "List coupon redemptions",
                       parameters: [
                         path_parameter(:id),
                         query_parameter(:payment_type, type: :string),
                         query_parameter(:search, type: :string),
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer),
                         query_parameter(:sort_by, type: :string),
                         query_parameter(:sort_order, enum: SortConstants::Order::ALL)
                       ], errors: [ 401, 403, 404 ])
      }

      user_coupon_filters = [
        query_parameter(:coupon_id, format: :uuid),
        query_parameter(:user_id, format: :uuid),
        query_parameter(:product_id, format: :uuid),
        query_parameter(:payment_type, type: :string),
        query_parameter(:search, type: :string),
        query_parameter(:page, type: :integer),
        query_parameter(:limit, type: :integer),
        query_parameter(:sort_by, type: :string),
        query_parameter(:sort_order, enum: SortConstants::Order::ALL)
      ]
      paths["/v1/admin/payment/user_coupons"] = {
        get: operation(tags: "Admin / User Coupons", summary: "List and filter coupon redemptions for admins",
                       parameters: user_coupon_filters, errors: [ 401, 403 ])
      }
      paths["/v1/admin/payment/user_coupons/{id}"] = {
        get: operation(tags: "Admin / User Coupons", summary: "Get user coupon redemption details",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }

      paths["/v1/accesses"] = {
        get: operation(tags: "Accesses", summary: "List the current user's product access", errors: [ 401 ])
      }
      paths["/v1/accesses/active"] = {
        get: operation(tags: "Accesses", summary: "List active product access", errors: [ 401 ])
      }
      paths["/v1/accesses/check"] = {
        get: operation(tags: "Accesses", summary: "Check access to a product",
                       parameters: [ query_parameter(:product_id, required: true, format: :uuid) ], errors: [ 401 ])
      }
      paths["/v1/accesses/{id}"] = {
        delete: operation(tags: "Accesses", summary: "Revoke owned product access",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }

      feedback_filters = %i[status category priority search].map { |name| query_parameter(name) }
      paths["/v1/admin/feedbacks"] = {
        get: operation(tags: "Admin / Feedbacks", summary: "List and filter user feedbacks for admins",
                       parameters: feedback_filters + [
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer),
                         query_parameter(:sort_by, type: :string),
                         query_parameter(:sort_order, enum: SortConstants::Order::ALL)
                       ],
                       errors: [ 401, 403 ])
      }
      paths["/v1/admin/feedbacks/{id}"] = {
        get: operation(tags: "Admin / Feedbacks", summary: "Get feedback details",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        patch: operation(tags: "Admin / Feedbacks", summary: "Update feedback status and admin notes",
                         parameters: [ path_parameter(:id) ], body: ref(:admin_feedback_update_request), errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / Feedbacks", summary: "Delete or discard feedback",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }

      paths["/v1/feedbacks"] = {
        get: operation(tags: "Feedbacks", summary: "List the current user's submitted feedbacks", errors: [ 401 ]),
        post: operation(tags: "Feedbacks", summary: "Submit feedback", success: 201,
                        body: ref(:feedback_request), errors: [ 401, 422 ])
      }
      paths["/v1/feedbacks/{id}"] = {
        get: operation(tags: "Feedbacks", summary: "Get owned feedback details",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }

      asset_filters = %i[search type format source status sort_by sort_order].map { |name| query_parameter(name) }
      paths["/v1/admin/assets"] = {
        get: operation(tags: "Admin / Assets", summary: "List and filter assets for admins",
                       parameters: asset_filters + [
                         query_parameter(:record_scope, enum: AssetConstants::RecordScope::VALUES,
                                                        description: "parents returns only top-level assets, children returns thumbnails/subtitles, all returns both."),
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer),
                         query_parameter(:discarded, type: :boolean)
                       ],
                       errors: [ 401, 403 ])
      }
      paths["/v1/admin/assets/storage_stats"] = {
        get: operation(tags: "Admin / Assets", summary: "Get database, Garage partition, and host storage statistics",
                       description: "Super-admin only.", errors: [ 401, 403, 503 ])
      }
      paths["/v1/admin/assets/bin"] = {
        delete: operation(tags: "Admin / Assets", summary: "Permanently empty the asset recycle bin",
                          errors: [ 401, 403, 422 ])
      }
      %w[discard_batch undiscard_batch destroy_batch].each do |action|
        paths["/v1/admin/assets/#{action}"] = {
          post: operation(tags: "Admin / Assets", summary: "#{action.humanize} assets",
                          body: ref(:id_batch_request), errors: [ 401, 403, 404, 422 ])
        }
      end
      paths["/v1/admin/assets/uploads"] = {
        post: operation(tags: "Admin / Assets", summary: "Upload and persist an asset via admin",
                        description: "Stores the upload immediately. Compressible media and SVG-to-PNG conversion are processed asynchronously by the dedicated media queue. Upload limits are selected independently for video, audio, image, and other formats.",
                        success: 201,
                        body: ref(:asset_upload_request), errors: [ 401, 403, 422, 500 ],
                        success_schema: ref(:asset_upload_response))
      }
      paths["/v1/admin/assets/uploads"][:post][:requestBody] = {
        required: true,
        content: {
          "multipart/form-data" => {
            schema: ref(:asset_upload_request)
          }
        }
      }
      paths["/v1/admin/assets/uploads/init"] = {
        post: operation(tags: "Admin / Assets", summary: "Initialize a direct-to-storage presigned upload via admin",
                        success: 201,
                        body: ref(:direct_upload_init_request), errors: [ 401, 403, 422, 500, 501 ],
                        success_schema: ref(:direct_upload_init_response))
      }
      paths["/v1/admin/assets/uploads/{id}/parts"] = {
        post: operation(tags: "Admin / Assets", summary: "Presign additional parts for an admin direct upload",
                        parameters: [ path_parameter(:id) ],
                        body: ref(:direct_upload_parts_request), errors: [ 401, 403, 404, 409, 422, 500 ],
                        success_schema: ref(:direct_upload_parts_response))
      }
      paths["/v1/admin/assets/uploads/{id}/complete"] = {
        post: operation(tags: "Admin / Assets", summary: "Complete an admin direct-to-storage upload",
                        parameters: [ path_parameter(:id) ],
                        body: ref(:direct_upload_complete_request), errors: [ 401, 403, 404, 409, 422, 500 ],
                        success_schema: ref(:asset_upload_response))
      }
      paths["/v1/admin/assets/uploads/{id}"] = {
        delete: operation(tags: "Admin / Assets", summary: "Abort an admin pending direct upload",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 500 ])
      }
      paths["/v1/admin/assets/{id}"] = {
        get: operation(tags: "Admin / Assets", summary: "Get an admin-managed asset",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        patch: operation(tags: "Admin / Assets", summary: "Update an admin-managed asset",
                         parameters: [ path_parameter(:id) ], body: ref(:asset_update_request),
                         errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / Assets", summary: "Permanently destroy an asset",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      %w[discard undiscard].each do |action|
        paths["/v1/admin/assets/{id}/#{action}"] = {
          post: operation(tags: "Admin / Assets", summary: "#{action.capitalize} an asset",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
        }
      end
      paths["/v1/admin/assets/{id}/compress"] = {
        post: operation(tags: "Admin / Assets", summary: "Manually trigger background compression for an asset",
                        parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ],
                        success_schema: ref(:asset_operation_response))
      }
      paths["/v1/admin/assets/{id}/download"] = {
        get: operation(tags: "Admin / Assets", summary: "Get a signed attachment URL for an asset",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      paths["/v1/admin/assets/{id}/thumbnail/regenerate"] = {
        post: operation(tags: "Admin / Assets", summary: "Queue video thumbnail regeneration",
                        success: 202, parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ],
                        success_schema: ref(:asset_operation_response))
      }
      paths["/v1/admin/assets/{id}/thumbnail/upload"] = {
        post: operation(tags: "Admin / Assets", summary: "Upload and replace a thumbnail for a compressible video or audio asset",
                        description: "Stores image thumbnails as uploaded. SVG thumbnails are queued for PNG conversion by the media worker. Limited by MEDIA_MAX_IMAGE_SIZE_MB.",
                        parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422, 500 ])
      }
      paths["/v1/admin/assets/{id}/thumbnail/upload"][:post][:requestBody] = {
        required: true,
        content: {
          "multipart/form-data" => {
            schema: ref(:asset_thumbnail_upload_request)
          }
        }
      }
      paths["/v1/admin/assets/{id}/subtitle/upload"] = {
        post: operation(tags: "Admin / Assets", summary: "Upload an SRT or WebVTT subtitle for a compressible video or audio asset",
                        description: "Accepts an SRT (.srt) or WebVTT (.vtt) file, stores it as type/format subtitle using raw object storage, and limits it with MEDIA_MAX_OTHER_SIZE_MB. Subtitle files require no media processing.",
                        parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422, 500 ])
      }
      paths["/v1/admin/assets/{id}/subtitle/upload"][:post][:requestBody] = {
        required: true,
        content: {
          "multipart/form-data" => {
            schema: ref(:asset_subtitle_upload_request)
          }
        }
      }

      paths["/v1/assets"] = {
        get: operation(tags: "Assets", summary: "List stored assets",
                       description: "Optional type filter matches AssetType (#{AssetConstants::AssetType::ALL.join(', ')}).",
                       parameters: [
                         query_parameter(:type, enum: AssetConstants::AssetType::ALL, description: "Filter by asset type"),
                         query_parameter(:record_scope, enum: AssetConstants::RecordScope::VALUES,
                                                        description: "parents returns only top-level assets, children returns thumbnails/subtitles, all returns both."),
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer)
                       ],
                       security: nil, errors: []),
        post: operation(tags: "Assets", summary: "Create an asset record", success: 201,
                        body: ref(:asset_request), errors: [ 401, 403, 422 ])
      }
      paths["/v1/assets/{id}"] = {
        get: operation(tags: "Assets", summary: "Get asset record",
                       security: nil, parameters: [ path_parameter(:id) ], errors: [ 404 ]),
        patch: operation(tags: "Assets", summary: "Update asset record",
                         parameters: [ path_parameter(:id) ], body: ref(:asset_update_request), errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Assets", summary: "Delete asset record",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      paths["/v1/assets/{id}/playback"] = {
        get: operation(tags: "Assets", summary: "Get progressive playback delivery URL",
                       description: "Authorizes the logical asset and returns a short-lived provider-backed playback URL. Core does not proxy media bytes for the Garage production path.",
                       parameters: [ path_parameter(:id) ],
                       errors: [ 401, 403, 404, 409, 422, 503 ],
                       success_schema: ref(:asset_playback_response))
      }
      paths["/v1/assets/{id}/subtitles/{subtitle_id}"] = {
        get: operation(tags: "Assets", summary: "Stream subtitle file normalized as WebVTT",
                       description: "Serves the subtitle file for the specified asset normalized to standard WebVTT format (text/vtt; charset=utf-8). Fallback endpoint for external or standalone media players.",
                       parameters: [ path_parameter(:id), path_parameter(:subtitle_id) ],
                       errors: [ 401, 403, 404, 503 ])
      }

      paths["/v1/notifications"] = {
        get: operation(tags: "Notifications", summary: "List the current user's in-app notifications",
                       parameters: [ query_parameter(:filter), query_parameter(:page, type: :integer),
                                     query_parameter(:limit, type: :integer) ], errors: [ 401 ])
      }
      paths["/v1/notifications/unread_count"] = {
        get: operation(tags: "Notifications", summary: "Get the current user's unread notification count",
                       errors: [ 401 ])
      }
      paths["/v1/notifications/read_all"] = {
        put: operation(tags: "Notifications", summary: "Mark all current-user notifications as read",
                       errors: [ 401 ])
      }
      paths["/v1/notifications/{id}/read"] = {
        put: operation(tags: "Notifications", summary: "Mark a current-user notification as read",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 404 ])
      }
      paths["/v1/notifications/{id}"] = {
        delete: operation(tags: "Notifications", summary: "Remove a current-user notification",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 404 ])
      }

      room_parameter = query_parameter(:room_id, required: false, format: :uuid,
                                       description: "Uses or creates the current room when omitted")
      paths["/v1/chat/messages"] = {
        get: operation(tags: "Chat", summary: "Get room message history",
                       parameters: [
                         room_parameter,
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer)
                       ], errors: [ 401, 404 ]),
        post: operation(tags: "Chat", summary: "Persist and queue a message for a chat room",
                        body: ref(:ai_chat_request), errors: [ 401, 422, 500, 503 ],
                        success_schema: ref(:ai_chat_response))
      }
      paths["/v1/chat/messages/destroy_all"] = {
        delete: operation(tags: "Chat", summary: "Clear a room's messages", parameters: [ room_parameter ], errors: [ 401, 404 ])
      }
      paths["/v1/chat/messages/{id}"] = {
        get: operation(tags: "Chat", summary: "Get a chat message",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 404 ]),
        put: operation(tags: "Chat", summary: "Update a chat message",
                       parameters: [ path_parameter(:id) ], body: ref(:ai_message_update_request),
                       errors: [ 401, 404, 422 ]),
        delete: operation(tags: "Chat", summary: "Delete a chat message",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 404 ])
      }
      paths["/v1/chat/presets"] = {
        get: operation(tags: "Chat", summary: "List enabled slash-command AI presets",
                       errors: [ 401 ])
      }
      paths["/v1/chat/rooms"] = {
        get: operation(tags: "Chat", summary: "List chat rooms",
                       parameters: [
                         query_parameter(:search, type: :string, description: "Filter chat rooms by title"),
                         query_parameter(:page, type: :integer),
                         query_parameter(:limit, type: :integer)
                       ], errors: [ 401 ]),
        post: operation(tags: "Chat", summary: "Create a chat room", success: 201,
                        body: ref(:ai_room_request), errors: [ 401, 422 ])
      }
      paths["/v1/chat/rooms/{id}/cancel"] = {
        post: operation(tags: "Chat", summary: "Cancel active AI response generation in a chat room",
                        parameters: [ path_parameter(:id) ], errors: [ 401, 404 ])
      }
      paths["/v1/chat/rooms/{id}"] = {
        get: operation(tags: "Chat", summary: "Get a chat room",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 404 ]),
        put: operation(tags: "Chat", summary: "Update a chat room",
                       parameters: [ path_parameter(:id) ], body: ref(:ai_room_update_request),
                       errors: [ 401, 404, 422 ]),
        delete: operation(tags: "Chat", summary: "Delete a chat room",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 404 ])
      }

      paths["/v1/admin/ai/profiles"] = {
        get: operation(
          tags: "Admin / AI",
          summary: "List AI profiles",
          parameters: [
            query_parameter(:search, type: :string),
            query_parameter(:provider, enum: AiConstants::Provider::ALL),
            query_parameter(:model, type: :string),
            query_parameter(:status, type: :string),
            query_parameter(:enabled, type: :boolean),
            query_parameter(:page, type: :integer),
            query_parameter(:limit, type: :integer),
            query_parameter(:sort_by, type: :string),
            query_parameter(:sort_order, enum: SortConstants::Order::ALL)
          ],
          errors: [ 401, 403 ]
        ),
        post: operation(tags: "Admin / AI", summary: "Create an AI profile",
                        body: ref(:ai_profile_create_request), success: 201, errors: [ 401, 403, 422 ])
      }
      paths["/v1/admin/ai/profiles/config"] = {
        get: operation(tags: "Admin / AI", summary: "Get AI configuration, providers, models, and pricing",
                       errors: [ 401, 403 ])
      }
      paths["/v1/admin/ai/profiles/sync_prices"] = {
        post: operation(tags: "Admin / AI", summary: "Sync AI model prices from upstream and return updated configuration",
                        errors: [ 401, 403 ])
      }
      paths["/v1/admin/ai/profiles/{id}"] = {
        get: operation(tags: "Admin / AI", summary: "Get an AI profile",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        put: operation(tags: "Admin / AI", summary: "Update an AI profile",
                       parameters: [ path_parameter(:id) ], body: ref(:ai_profile_update_request),
                       errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / AI", summary: "Destroy a custom AI profile",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
      }
      paths["/v1/admin/ai/prices"] = {
        get: operation(
          tags: "Admin / AI",
          summary: "List AI model prices",
          parameters: [
            query_parameter(:search, type: :string),
            query_parameter(:provider, type: :string),
            query_parameter(:discarded, type: :boolean),
            query_parameter(:page, type: :integer),
            query_parameter(:limit, type: :integer),
            query_parameter(:sort_by, type: :string),
            query_parameter(:sort_order, enum: SortConstants::Order::ALL)
          ],
          errors: [ 401, 403 ]
        ),
        post: operation(tags: "Admin / AI", summary: "Create an AI model price",
                        body: ref(:ai_price_create_request), success: 201, errors: [ 401, 403, 422 ])
      }
      paths["/v1/admin/ai/prices/sync"] = {
        post: operation(tags: "Admin / AI", summary: "Sync upstream AI model prices with detailed report",
                        errors: [ 401, 403, 502 ])
      }
      paths["/v1/admin/ai/prices/{id}"] = {
        get: operation(tags: "Admin / AI", summary: "Get an AI model price",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ]),
        put: operation(tags: "Admin / AI", summary: "Update an AI model price",
                       parameters: [ path_parameter(:id) ], body: ref(:ai_price_update_request),
                       errors: [ 401, 403, 404, 422 ]),
        delete: operation(tags: "Admin / AI", summary: "Permanently destroy an AI model price",
                          parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404, 422 ])
      }
      paths["/v1/admin/ai/prices/{id}/discard"] = {
        post: operation(tags: "Admin / AI", summary: "Soft-delete an AI model price",
                        parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      paths["/v1/admin/ai/prices/{id}/undiscard"] = {
        post: operation(tags: "Admin / AI", summary: "Restore a discarded AI model price",
                        parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }
      paths["/v1/admin/ai/runs"] = {
        get: operation(
          tags: "Admin / AI",
          summary: "List AI runs",
          parameters: [
            query_parameter(:feature, enum: AiConstants::RunFeature::ALL),
            query_parameter(:status, enum: AiConstants::RunStatus::ALL),
            query_parameter(:provider, enum: AiConstants::Provider::ALL),
            query_parameter(:model, type: :string),
            query_parameter(:profile_id, type: :string),
            query_parameter(:user_id, type: :string),
            query_parameter(:search, type: :string),
            query_parameter(:page, type: :integer),
            query_parameter(:limit, type: :integer),
            query_parameter(:sort_by, type: :string),
            query_parameter(:sort_order, enum: SortConstants::Order::ALL)
          ],
          errors: [ 401, 403 ]
        )
      }
      paths["/v1/admin/ai/runs/{id}"] = {
        get: operation(tags: "Admin / AI", summary: "Get an AI run",
                       parameters: [ path_parameter(:id) ], errors: [ 401, 403, 404 ])
      }

      paths["/v1/speech/tts"] = {
        post: operation(
          tags: "Speech",
          summary: "Synthesize speech from text (MP3) or queue TTS for a chat message",
          description: "Send text for a sync MP3 response, or message_id to queue Azure TTS for that chat message. When queued TTS completes, NotificationChannel delivers tts_ready with data.assets (full Asset list); tts_failed sends assets: []. Chat history exposes the same assets on each message.",
          body: ref(:speech_tts_request),
          errors: [ 401, 404, 422, 500, 503 ]
        )
      }
      paths["/v1/speech/tts"][:post][:responses]["200"] = {
        description: "MP3 audio (sync) or queued JSON (async message_id)",
        content: {
          "audio/mpeg" => {
            schema: { type: :string, format: :binary }
          },
          JSON_CONTENT => {
            schema: ref(:speech_tts_queued_response)
          }
        }
      }

      paths["/v1/speech/stt"] = {
        post: operation(
          tags: "Speech",
          summary: "Transcribe speech from an audio file or audio URL",
          success_schema: ref(:speech_stt_response),
          errors: [ 401, 422, 500 ]
        )
      }
      paths["/v1/speech/stt"][:post][:requestBody] = {
        required: true,
        content: {
          "multipart/form-data" => { schema: ref(:speech_stt_file_request) },
          JSON_CONTENT => { schema: ref(:speech_stt_url_request) }
        }
      }

      paths["/v1/settings/public"] = {
        get: operation(
          tags: "Settings",
          summary: "Read public runtime settings",
          security: nil,
          errors: []
        )
      }
      paths["/v1/admin/settings"] = {
        get: operation(
          tags: "Admin / Settings",
          summary: "List and filter runtime settings",
          parameters: [
            query_parameter(:category, enum: SettingConstants::Category::ALL),
            query_parameter(:search),
            query_parameter(:page, type: :integer),
            query_parameter(:limit, type: :integer),
            query_parameter(:sort_by, enum: SortConstants::Columns::SETTING),
            query_parameter(:sort_order, enum: SortConstants::Order::ALL)
          ],
          errors: [ 401, 403 ]
        )
      }
      paths["/v1/admin/settings/{id}"] = {
        get: operation(
          tags: "Admin / Settings",
          summary: "Get a runtime setting",
          parameters: [ path_parameter(:id) ],
          errors: [ 401, 403, 404 ]
        ),
        put: operation(
          tags: "Admin / Settings",
          summary: "Update a runtime setting value",
          parameters: [ path_parameter(:id) ],
          body: ref(:admin_setting_update_request),
          errors: [ 401, 403, 404, 422 ]
        )
      }
      paths["/v1/admin/settings/{id}/reset"] = {
        post: operation(
          tags: "Admin / Settings",
          summary: "Reset a runtime setting back to its default value",
          parameters: [ path_parameter(:id) ],
          errors: [ 401, 403, 404 ]
        )
      }
      paths["/v1/admin/settings/sync"] = {
        post: operation(
          tags: "Admin / Settings",
          summary: "Sync default runtime settings from the registry without overwriting customized values",
          errors: [ 401, 403 ]
        )
      }

      paths.each_value do |methods|
        methods.each_value do |definition|
          definition[:parameters] = COMMON_HEADERS + definition.fetch(:parameters, [])
        end
      end

      paths.freeze
    end
  end
end
