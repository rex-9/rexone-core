# app/services/storage_service/base.rb

module StorageService
  class Base
    def upload(file, options = {})
      raise NotImplementedError, "#{self.class} must implement #upload"
    end

    def delete(identifier, options = {})
      raise NotImplementedError, "#{self.class} must implement #delete"
    end

    def url(identifier, options = {})
      raise NotImplementedError, "#{self.class} must implement #url"
    end

    def move(source, destination, options = {})
      raise NotImplementedError, "#{self.class} must implement #move"
    end

    def copy(source, destination, options = {})
      raise NotImplementedError, "#{self.class} must implement #copy"
    end

    def exists?(identifier)
      raise NotImplementedError, "#{self.class} must implement #exists?"
    end

    def list(prefix = nil)
      raise NotImplementedError, "#{self.class} must implement #list"
    end

    def download(identifier, destination_path = nil)
      raise NotImplementedError, "#{self.class} must implement #download"
    end

    def playback_url(asset, expires_in:, **options)
      raise NotImplementedError, "#{self.class} must implement #playback_url"
    end

    def storage_stats
      raise NotImplementedError, "#{self.class} must implement #storage_stats"
    end

    def supports_direct_upload?
      false
    end

    def init_direct_upload(**)
      raise NotImplementedError, "#{self.class} must implement #init_direct_upload"
    end

    def presign_upload_parts(**)
      raise NotImplementedError, "#{self.class} must implement #presign_upload_parts"
    end

    def complete_direct_upload(**)
      raise NotImplementedError, "#{self.class} must implement #complete_direct_upload"
    end

    def abort_multipart_upload(**)
      false
    end

    def configure_bucket_cors!(origins: nil)
      false
    end
  end
end
