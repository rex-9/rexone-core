# frozen_string_literal: true

require "rails_helper"

RSpec.describe "V1 Asset Direct Uploads", type: :request do
  let(:user) { create(:user) }
  let(:other_user) { create(:user) }
  let(:admin) { create(:user) }
  let(:user_token) { jwt_for(user) }
  let(:other_token) { jwt_for(other_user) }
  let(:admin_token) { jwt_for(admin) }
  let(:user_headers) { authorization_headers(user_token) }
  let(:other_headers) { authorization_headers(other_token) }
  let(:admin_headers) { authorization_headers(admin_token) }

  before do
    allow(CacheService).to receive(:read) do |key|
      if key.include?(user.id.to_s)
        user_token
      elsif key.include?(other_user.id.to_s)
        other_token
      elsif key.include?(admin.id.to_s)
        admin_token
      end
    end
    allow(CacheService).to receive(:write)
    allow(StorageService::Client).to receive(:supports_direct_upload?).and_return(true)
    allow(StorageService::Client).to receive(:url) { |key| "https://storage.example.com/#{key}" }
  end

  it "runs full init -> parts -> complete flow for an authenticated user" do
    grant_asset_create_permission(user)
    grant_asset_create_permission(other_user)

    expires_at = Time.zone.parse("2026-12-16 12:00:00 UTC")
    allow(StorageService::Client).to receive(:init_direct_upload).and_return(
      strategy: MediaConstants::DirectUpload::STRATEGY_MULTIPART,
      storage_key: "user/#{user.id}/general_talk_1.m4a",
      upload_id: "mpu-user-1",
      part_size: MediaConstants::DirectUpload::DEFAULT_PART_SIZE_BYTES,
      total_parts: 2,
      parts: [ { part_number: 1, url: "https://s3.example.com/p1" } ],
      expires_at: expires_at
    )

    post "/v1/assets/uploads/init",
         params: { filename: "talk.m4a", size_bytes: 12.megabytes, type: "general" },
         headers: user_headers

    expect(response).to have_http_status(:created)
    json = JSON.parse(response.body)
    asset_id = json.dig("data", "asset", "id")
    expect(json.dig("data", "upload", "upload_id")).to eq("mpu-user-1")

    allow(StorageService::Client).to receive(:presign_upload_parts).and_return(
      parts: [ { part_number: 2, url: "https://s3.example.com/p2" } ],
      expires_at: expires_at
    )
    post "/v1/assets/uploads/#{asset_id}/parts",
         params: { part_numbers: [ 2 ] },
         headers: user_headers

    expect(response).to have_http_status(:ok)
    expect(JSON.parse(response.body).dig("data", "parts", 0, "part_number")).to eq(2)

    allow(StorageService::Client).to receive(:complete_direct_upload).and_return(
      storage_key: "user/#{user.id}/general_talk_1.m4a",
      url: "https://storage.example.com/user/#{user.id}/general_talk_1.m4a",
      bytes: 12.megabytes,
      etag: '"done"'
    )
    allow(Media::CompressMediaJob).to receive(:perform_later)

    post "/v1/assets/uploads/#{asset_id}/complete",
         params: { parts: [ { part_number: 1, etag: '"a"' }, { part_number: 2, etag: '"b"' } ] },
         headers: user_headers

    expect(response).to have_http_status(:ok)
    completed = JSON.parse(response.body)
    expect(completed.dig("meta", "storage_details", "bytes")).to eq(12.megabytes)

    # Another user cannot access the asset
    delete "/v1/assets/uploads/#{asset_id}", headers: other_headers
    expect(response).to have_http_status(:not_found)

    # Completed assets cannot be aborted via the pending upload endpoint
    delete "/v1/assets/uploads/#{asset_id}", headers: user_headers
    expect(response).to have_http_status(:conflict)
  end

  it "supports aborting a pending upload and enforcing admin IAM permissions" do
    grant_asset_create_permission(user)
    grant_admin_role(admin)
    grant_admin_permissions(admin, "assets", :create)

    expires_at = Time.zone.parse("2026-12-16 12:00:00 UTC")
    allow(StorageService::Client).to receive(:init_direct_upload).and_return(
      strategy: MediaConstants::DirectUpload::STRATEGY_SINGLE,
      storage_key: "admin/general_banner_1.png",
      upload_id: nil,
      part_size: 4096,
      total_parts: 1,
      parts: [ { part_number: 1, url: "https://s3.example.com/put" } ],
      expires_at: expires_at
    )

    post "/v1/admin/assets/uploads/init",
         params: { filename: "banner.png", size_bytes: 4096 },
         headers: user_headers
    expect(response).to have_http_status(:forbidden)

    post "/v1/admin/assets/uploads/init",
         params: { filename: "banner.png", size_bytes: 4096 },
         headers: admin_headers
    expect(response).to have_http_status(:created)
    admin_asset_id = JSON.parse(response.body).dig("data", "asset", "id")

    allow(StorageService::Client).to receive(:delete).and_return(true)
    delete "/v1/admin/assets/uploads/#{admin_asset_id}", headers: admin_headers
    expect(response).to have_http_status(:ok)
    expect(Asset.find_by(id: admin_asset_id)).to be_nil
  end

  def grant_asset_create_permission(account)
    role = Iam::Role.find_or_create_by!(name: "asset_uploader")
    permission = Iam::Permission.find_or_create_by!(action: "create", resource: "assets")
    Iam::RolePermission.find_or_create_by!(role: role, permission: permission)
    Iam::UserRole.find_or_create_by!(user: account, role: role)
  end
end
