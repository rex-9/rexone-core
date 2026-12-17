# frozen_string_literal: true

# Owns all admin-scoped asset upload endpoints (/v1/admin/assets/uploads and
# /v1/admin/assets/uploads/*) under ASSETS IAM permissions.
class V1::Admin::AssetUploadsController < V1::ApplicationController
  include DirectAssetUploadable

  before_action :set_asset, only: %i[create_parts create_complete destroy]

  private

  def admin_upload_namespace?
    true
  end
end
