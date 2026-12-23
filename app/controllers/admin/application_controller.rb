# All Administrate controllers inherit from this
# `Administrate::ApplicationController`, making it the ideal place to put
# authentication logic or other before_actions.
#
# If you want to add pagination or other controller-level concerns,
# you're free to overwrite the RESTful controller actions.
module Admin
  class ApplicationController < Administrate::ApplicationController
    before_action :authenticate_admin

    attr_reader :current_user

    # Required by the Administrate gem's layout helper hook; delegates to AppConfig::APP_NAME.
    def application_title
      AppConfig::APP_NAME
    end
    helper_method :application_title

    private

    def authenticate_admin
      AdminAuthService.http_basic_authenticate(self)
    end

    # Override this value to specify the number of elements to display at a time
    # on index pages. Defaults to 20.
    # def records_per_page
    #   params[:per_page] || 20
    # end
  end
end
