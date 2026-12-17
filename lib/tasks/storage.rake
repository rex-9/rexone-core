# frozen_string_literal: true

namespace :storage do
  desc "Configure Garage S3 bucket CORS rules for direct browser single/multipart uploads"
  task configure_cors: :environment do
    if StorageService::Client.configure_bucket_cors!
      puts "Configured S3 bucket CORS successfully."
    else
      puts "Active storage adapter does not use S3 bucket CORS."
    end
  end
end
