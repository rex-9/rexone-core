# frozen_string_literal: true

# app/controllers/v1/settings_controller.rb
class V1::SettingsController < V1::ApplicationController
  skip_before_action :authenticate_user!, only: [ :read_public ]
  skip_before_action :enforce_active_platform_session!, only: [ :read_public ]
  skip_before_action :authorize_action!, only: [ :read_public ]

  # GET /v1/settings/public
  def read_public
    render_json_response(
      status_code: 200,
      message: MessageService::Setting.t(MessageService::Setting::FETCHED),
      data: SettingService.public_map,
      meta: {
        media: {
          extensions: {
            image: AssetConstants::AssetFormat::IMAGE_EXTENSIONS,
            audio: AssetConstants::AssetFormat::AUDIO_EXTENSIONS,
            video: AssetConstants::AssetFormat::VIDEO_EXTENSIONS,
            doc: AssetConstants::AssetFormat::DOC_EXTENSIONS,
            zip: AssetConstants::AssetFormat::ZIP_EXTENSIONS,
            subtitle: AssetConstants::AssetFormat::SUBTITLE_EXTENSIONS
          }
        }
      }
    )
  end
end
