# frozen_string_literal: true

# Owns all user-scoped asset upload endpoints (/v1/assets/uploads and
# /v1/assets/uploads/*), kept separate from V1::AssetsController.
class V1::AssetUploadsController < V1::ApplicationController
  include DirectAssetUploadable

  before_action :set_asset, only: %i[create_parts create_complete destroy]
  before_action :ensure_asset_ownership!, only: %i[create_parts create_complete destroy]

  private

  def ensure_asset_ownership!
    return if @asset&.owned_by?(current_user)

    render_json_response(status_code: 404, message: asset_message(MessageService::Asset::NOT_FOUND))
  end
end
