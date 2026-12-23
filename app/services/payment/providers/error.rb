# frozen_string_literal: true

# app/services/payment/providers/error.rb
module Payment
  module Providers
    class Error < StandardError
      class Signature < self; end
      class Transient < self; end
      class Verification < self; end
    end
  end
end
