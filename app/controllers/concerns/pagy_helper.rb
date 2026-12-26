# frozen_string_literal: true

# app/controllers/concerns/pagy_helper.rb
#
# Pagy defaults to limit: 20 when no params are provided.
# We override to return all records as a single page when
# the client omits both page and limit params.
module PagyHelper
  def pagy(method = :offset, scope, **options)
    pagination_params = params.permit(:page, :limit)
    page = options[:page] || pagination_params[:page]
    limit = options[:limit] || pagination_params[:limit]

    if page.blank? && limit.blank?
      count = scope.count(:all)
      return super(method, scope, **options.merge(page: 1, limit: [ count, 1 ].max))
    end

    merged = {}
    merged[:page] = parse_positive_pagination_integer(page, :page) if page.present?
    merged[:limit] = parse_positive_pagination_integer(limit, :limit) if limit.present?
    super(method, scope, **options.merge(merged))
  end

  private

  def parse_positive_pagination_integer(raw_value, option_name)
    parsed = Integer(raw_value.to_s, 10)
    if parsed < 1 || parsed > Pagy::Offset::MAX_OFFSET
      raise Pagy::OptionError.new(nil, option_name, ">= 1", raw_value)
    end

    parsed
  rescue ArgumentError
    raise Pagy::OptionError.new(nil, option_name, ">= 1", raw_value)
  end
end
