# app/serializers/asset_serializer.rb

class AssetSerializer < ApplicationSerializer
  attributes :id, :name, :description, :metadata, :type, :format, :extension, :size_bytes, :duration_secs, :source, :status, :storage_key, :extracted_text, :assetable_type, :assetable_id, :parent_asset_id, :discarded_at, :created_at, :updated_at

  attribute :title do |asset|
    Asset.clean_title(
      asset.title.presence || asset.name,
      type: asset.type,
      format: asset.format,
      storage_key: asset.storage_key
    )
  end

  attribute :url do |asset|
    asset.storage_url
  end

  attribute :children do |asset|
    {
      thumbnail: AssetSerializer.record_attributes(asset.thumbnail),
      subtitles: AssetSerializer.collection_attributes(asset.subtitles)
    }
  end

  belongs_to :creator, serializer: UserSerializer, id_method_name: :created_by_id, optional: true
end
