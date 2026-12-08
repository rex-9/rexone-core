# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Internal test coupon (TEST100) access control", type: :request do
  let(:super_admin_role) { Iam::Role.find_or_create_by!(name: IamConstants::Role::SUPER_ADMIN) { |r| r.system = true } }
  let(:test_admin_role) { Iam::Role.find_or_create_by!(name: IamConstants::Role::TEST_ADMIN) { |r| r.system = true } }
  let(:product) { create(:payment_product, unit_amount: 2_500, currency: "usd") }

  let!(:internal_coupon) do
    attrs = SeedConstants::DefaultCoupons::INTERNAL_TEST_100
    create(
      :payment_coupon,
      code: attrs[:code],
      title: attrs[:title],
      description: attrs[:description],
      coupon_type: attrs[:coupon_type],
      amount: attrs[:amount],
      provider: attrs[:provider],
      active: true,
      currency: "usd",
      target_role_ids: [ super_admin_role.id, test_admin_role.id ]
    )
  end

  def allow_session_cache(token)
    allow(CacheService).to receive(:read) { |k| k.to_s.start_with?("active_session:") ? token : nil }
    allow(CacheService).to receive(:write)
    allow(CacheService).to receive(:increment).and_return(1)
    allow(CacheService).to receive(:delete)
  end

  it "allows test_admin to validate TEST100 for $0.00 checkout" do
    tester = create(:user)
    tester.roles << test_admin_role
    grant_permissions(tester, "payment_coupons", :read)
    token = jwt_for(tester)
    allow_session_cache(token)

    post "/v1/payment/coupons/validate",
         params: { code: "TEST100", product_id: product.id },
         headers: authorization_headers(token)

    expect(response).to have_http_status(:ok)
    expect(response_data["valid"]).to be(true)
    expect(response_data["final_amount"]).to eq(0)
    expect(response_data.dig("coupon", "code")).to eq("TEST100")
  end

  it "allows super_admin to validate TEST100" do
    super_admin = create(:user)
    super_admin.roles << super_admin_role
    grant_permissions(super_admin, "payment_coupons", :read)
    token = jwt_for(super_admin)
    allow_session_cache(token)

    post "/v1/payment/coupons/validate",
         params: { code: "TEST100", product_id: product.id },
         headers: authorization_headers(token)
    expect(response).to have_http_status(:ok)
    expect(response_data["final_amount"]).to eq(0)
  end

  it "rejects regular users attempting to validate TEST100 with 422 COUPON_INVALID" do
    regular_user = create(:user)
    grant_permissions(regular_user, "payment_coupons", :read)
    token = jwt_for(regular_user)
    allow_session_cache(token)

    post "/v1/payment/coupons/validate",
         params: { code: "TEST100", product_id: product.id },
         headers: authorization_headers(token)

    expect(response).to have_http_status(:unprocessable_content)
    expect(response_status["success"]).to be(false)
  end

  it "rejects regular admins attempting to validate TEST100 with 422 COUPON_INVALID" do
    regular_admin = create(:user, :admin)
    grant_permissions(regular_admin, "payment_coupons", :read)
    token = jwt_for(regular_admin)
    allow_session_cache(token)

    post "/v1/payment/coupons/validate",
         params: { code: "TEST100", product_id: product.id },
         headers: authorization_headers(token)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response_status["success"]).to be(false)
  end
end
