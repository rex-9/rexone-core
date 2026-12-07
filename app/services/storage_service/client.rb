# app/services/storage_service/client.rb

module StorageService
  class Client
    class << self
      delegate :upload,
               :delete,
               :url,
               :move,
               :copy,
               :exists?,
               :list,
               :download,
               :playback_url,
               :storage_stats,
               to: :provider

      def reset_provider!
        @provider = nil
      end

      private

      def provider
        @provider ||= initialize_provider
      end

      def initialize_provider
        provider_name = SettingService.get(SettingConstants::Keys::STORAGE_PROVIDER).to_s.downcase.to_sym

        case provider_name
        when :garage
          Garage.new
        when :cloudinary
          Cloudinary.new
        when :local
          Local.new
        else
          raise Error, "Unknown storage provider: #{provider_name}"
        end
      end
    end
  end
end
