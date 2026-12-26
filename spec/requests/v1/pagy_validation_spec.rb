# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Pagination validation", type: :request do
  let(:user) { create(:user) }
  let(:token) { jwt_for(user) }
  let(:headers) { authorization_headers(token) }

  before do
    grant_permissions(user, IamConstants::Resource::FEEDBACKS, :read)
    allow(CacheService).to receive(:read).and_return(token)
    allow(CacheService).to receive(:write)
    create_list(:feedback, 3, user: user)
  end

  it "returns all records on page 1 when both page and limit are omitted" do
    get "/v1/feedbacks", headers: headers

    expect(response).to have_http_status(:ok)
    body = JSON.parse(response.body)
    expect(body["data"].length).to eq(3)
    expect(body.dig("meta", "pagination", "current_page")).to eq(1)
  end

  [
    { page: "abc" },
    { page: "0" },
    { page: "-2" },
    { limit: "abc" },
    { limit: "0" },
    { limit: "-5" },
    { page: (Pagy::Offset::MAX_OFFSET + 1).to_s },
    { limit: (Pagy::Offset::MAX_OFFSET + 1).to_s }
  ].each do |invalid_params|
    it "returns 400 INVALID_PAGINATION for #{invalid_params.inspect}" do
      get "/v1/feedbacks", params: invalid_params, headers: headers

      expect(response).to have_http_status(:bad_request)
      body = JSON.parse(response.body)
      expect(body.dig("status", "message")).to eq(MessageService::Common.t(MessageService::Common::BAD_REQUEST))
      expect(body.dig("status", "error")).to eq(MessageService::Common.t(MessageService::Common::INVALID_PAGINATION))
    end
  end
end
