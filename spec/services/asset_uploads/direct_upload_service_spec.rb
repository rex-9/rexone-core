# frozen_string_literal: true

require "rails_helper"

RSpec.describe AssetUploads::DirectUploadService do
  let(:user) { create(:user) }

  before do
    allow(StorageService::Client).to receive(:supports_direct_upload?).and_return(true)
    allow(StorageService::Client).to receive(:url) { |key| "https://storage.example.com/#{key}" }
  end

  describe ".init!" do
    it "raises UnsupportedError when storage adapter does not support direct upload" do
      allow(StorageService::Client).to receive(:supports_direct_upload?).and_return(false)

      expect do
        described_class.init!(user: user, filename: "clip.mp4", size_bytes: 1024)
      end.to raise_error(described_class::UnsupportedError) { |e| expect(e.status_code).to eq(501) }
    end

    it "rejects files exceeding format size limit" do
      expect do
        described_class.init!(user: user, filename: "avatar.png", size_bytes: 500.megabytes)
      end.to raise_error(described_class::ValidationError)
    end

    it "initializes single PUT upload for files at or below 10 MB" do
      expires_at = Time.zone.parse("2026-12-16 12:00:00 UTC")
      allow(StorageService::Client).to receive(:init_direct_upload).and_return(
        strategy: MediaConstants::DirectUpload::STRATEGY_SINGLE,
        storage_key: "user/#{user.id}/general_note_1.pdf",
        upload_id: nil,
        part_size: 2048,
        total_parts: 1,
        parts: [ { part_number: 1, url: "https://storage.example.com/presigned-put" } ],
        expires_at: expires_at
      )

      result = described_class.init!(
        user: user,
        filename: "note.pdf",
        size_bytes: 2048
      )

      expect(result[:asset]).to be_persisted
      expect(result[:asset].status).to eq(MediaConstants::Status::PENDING)
      expect(result[:asset].metadata.upload_strategy).to eq("single")
      expect(result[:upload][:parts].size).to eq(1)
    end

    it "initializes multipart upload for large files and tracks upload_id in metadata" do
      expires_at = Time.zone.parse("2026-12-16 12:00:00 UTC")
      allow(StorageService::Client).to receive(:init_direct_upload).and_return(
        strategy: MediaConstants::DirectUpload::STRATEGY_MULTIPART,
        storage_key: "user/#{user.id}/general_meeting_1.m4a",
        upload_id: "mpu-123",
        part_size: MediaConstants::DirectUpload::DEFAULT_PART_SIZE_BYTES,
        total_parts: 4,
        parts: (1..4).map { |n| { part_number: n, url: "https://storage.example.com/part-#{n}" } },
        expires_at: expires_at
      )

      result = described_class.init!(
        user: user,
        filename: "meeting.m4a",
        size_bytes: 25.megabytes,
        type: AssetConstants::AssetType::GENERAL
      )

      asset = result[:asset]
      expect(asset.metadata.upload_id).to eq("mpu-123")
      expect(asset.metadata.upload_strategy).to eq("multipart")
      expect(asset.metadata.upload_total_parts).to eq(4)
    end
  end

  describe ".complete!" do
    it "completes multipart upload, clears transient upload metadata, and queues media processing" do
      expires_at = Time.zone.parse("2026-12-16 12:00:00 UTC")
      allow(StorageService::Client).to receive(:init_direct_upload).and_return(
        strategy: MediaConstants::DirectUpload::STRATEGY_MULTIPART,
        storage_key: "user/#{user.id}/general_video_1.mp4",
        upload_id: "mpu-video",
        part_size: MediaConstants::DirectUpload::DEFAULT_PART_SIZE_BYTES,
        total_parts: 2,
        parts: [
          { part_number: 1, url: "https://storage.example.com/p1" },
          { part_number: 2, url: "https://storage.example.com/p2" }
        ],
        expires_at: expires_at
      )
      asset = described_class.init!(user: user, filename: "video.mp4", size_bytes: 12.megabytes)[:asset]

      allow(StorageService::Client).to receive(:complete_direct_upload).and_return(
        storage_key: asset.storage_key,
        url: "https://storage.example.com/#{asset.storage_key}",
        bytes: 12.megabytes,
        etag: '"abc"'
      )
      allow(Media::CompressMediaJob).to receive(:perform_later)
      allow(Media::GenerateVideoThumbnailJob).to receive(:perform_later)

      completed = described_class.complete!(
        asset: asset,
        parts: [
          { part_number: 1, etag: '"e1"' },
          { part_number: 2, etag: '"e2"' }
        ]
      )

      expect(completed.metadata.upload_id).to be_nil
      expect(completed.metadata.upload_strategy).to be_nil
      expect(completed.size_bytes).to eq(12.megabytes)
      expect(Media::CompressMediaJob).to have_received(:perform_later).with(asset_id: asset.id)
      expect(Media::GenerateVideoThumbnailJob).to have_received(:perform_later).with(asset_id: asset.id)
    end

    it "deletes uploaded object and rejects if actual S3 byte size exceeds limit" do
      expires_at = Time.zone.parse("2026-12-16 12:00:00 UTC")
      allow(StorageService::Client).to receive(:init_direct_upload).and_return(
        strategy: MediaConstants::DirectUpload::STRATEGY_SINGLE,
        storage_key: "user/#{user.id}/avatar_pic_1.png",
        upload_id: nil,
        part_size: 1024,
        total_parts: 1,
        parts: [ { part_number: 1, url: "https://storage.example.com/p1" } ],
        expires_at: expires_at
      )
      asset = described_class.init!(
        user: user,
        filename: "pic.png",
        size_bytes: 1024,
        type: AssetConstants::AssetType::AVATAR
      )[:asset]

      allow(StorageService::Client).to receive(:complete_direct_upload).and_return(
        storage_key: asset.storage_key,
        url: asset.url,
        bytes: 500.megabytes,
        etag: '"e1"'
      )
      allow(StorageService::Client).to receive(:delete)

      expect do
        described_class.complete!(asset: asset)
      end.to raise_error(described_class::ValidationError)
      expect(Asset.find_by(id: asset.id)).to be_nil
      expect(StorageService::Client).to have_received(:delete).with(asset.storage_key)
    end
  end

  describe ".abort!" do
    it "aborts multipart upload and destroys the pending asset" do
      expires_at = Time.zone.parse("2026-12-16 12:00:00 UTC")
      allow(StorageService::Client).to receive(:init_direct_upload).and_return(
        strategy: MediaConstants::DirectUpload::STRATEGY_MULTIPART,
        storage_key: "user/#{user.id}/general_doc_1.pdf",
        upload_id: "mpu-abort",
        part_size: MediaConstants::DirectUpload::DEFAULT_PART_SIZE_BYTES,
        total_parts: 3,
        parts: [],
        expires_at: expires_at
      )
      asset = described_class.init!(user: user, filename: "doc.pdf", size_bytes: 20.megabytes)[:asset]

      allow(StorageService::Client).to receive(:abort_multipart_upload).and_return(true)
      allow(StorageService::Client).to receive(:delete).and_return(true)

      described_class.abort!(asset: asset)

      expect(StorageService::Client).to have_received(:abort_multipart_upload).with(
        storage_key: asset.storage_key,
        upload_id: "mpu-abort"
      )
      expect(Asset.find_by(id: asset.id)).to be_nil
    end
  end
end
