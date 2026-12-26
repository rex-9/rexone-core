# app/controllers/v1/application_controller.rb

class V1::ApplicationController < ::ApplicationController
  rescue_from ActionController::ParameterMissing, with: :render_parameter_missing
  rescue_from Pagy::OptionError, with: :render_invalid_pagination

  private

  def render_parameter_missing(exception)
    render_json_response(
      status_code: 400,
      message: MessageService::Common.t(MessageService::Common::BAD_REQUEST),
      error: exception.message
    )
  end

  def render_invalid_pagination(_exception)
    render_json_response(
      status_code: 400,
      message: MessageService::Common.t(MessageService::Common::BAD_REQUEST),
      error: MessageService::Common.t(MessageService::Common::INVALID_PAGINATION)
    )
  end
end
