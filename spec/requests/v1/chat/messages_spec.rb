require "rails_helper"

RSpec.describe "V1 Chat Messages API", type: :request do
  include ActiveJob::TestHelper

  let(:user) { create(:user) }
  let(:token) { jwt_for(user) }
  let(:headers) { authorization_headers(token) }
  let(:room) { create(:chat_room, user: user) }

  before do
    allow(CacheService).to receive(:read).and_return(token)
    allow(CacheService).to receive(:write)
    grant_permissions(user, IamConstants::Resource::CHAT_MESSAGES, :read, :create, :update, :delete)
    clear_enqueued_jobs
  end

  describe "GET /v1/chat/messages" do
    it "uses default room when room_id parameter is omitted" do
      get "/v1/chat/messages", headers: headers

      expect(response).to have_http_status(:ok)
    end

    it "returns messages for given room" do
      create_list(:chat_message, 3, room: room)

      get "/v1/chat/messages", params: { room_id: room.id }, headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.size).to eq(3)
    end

    it "returns TTS assets on assistant messages" do
      allow(StorageService::Client).to receive(:url).and_return("https://cdn.example.com/speech.mp3")
      assistant_message = create(:chat_message, room: room, role: "assistant", content: "Hello there")
      create(
        :asset,
        type: "tts",
        format: "audio",
        source: "upload",
        url: "https://cdn.example.com/speech.mp3",
        storage_key: "dev/user/#{user.id}/tts/tts_message_#{assistant_message.id}_1789283588.mp3",
        assetable_type: "Chat::Message",
        assetable_id: assistant_message.id
      )
      assistant_message.update!(
        metadata: assistant_message.metadata.merge(
          "tts_status" => Chat::Message::STATUSES[:completed]
        )
      )

      get "/v1/chat/messages", params: { room_id: room.id }, headers: headers

      expect(response).to have_http_status(:ok)
      message = response_data.find { |item| item.dig("attributes", "id") == assistant_message.id }
      expect(message.dig("attributes", "metadata", "tts_status")).to eq("completed")
      expect(message.dig("attributes", "assets")).to contain_exactly(
        hash_including(
          "url" => "https://cdn.example.com/speech.mp3",
          "type" => "tts",
          "assetable_type" => "Chat::Message",
          "assetable_id" => assistant_message.id
        )
      )
    end

    it "prevents accessing messages of another user's room" do
      other_user = create(:user)
      other_room = create(:chat_room, user: other_user)

      get "/v1/chat/messages", params: { room_id: other_room.id }, headers: headers

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /v1/chat/messages" do
    it "queues an AI response when role is user and auto_respond is true without creating notifications" do
      expect {
        post "/v1/chat/messages",
             params: { message: "Hello AI", room_id: room.id },
             headers: headers
      }.to have_enqueued_job(Chat::ProcessMessageJob).and change(UserNotification, :count).by(0)

      expect(response).to have_http_status(:accepted)
      expect(response_data.dig("attributes", "content")).to eq("Hello AI")
      expect(response_meta["status"]).to eq("queued")
    end

    it "returns messages array when prompt is long and split into chunks" do
      repeats = (AiConstants::Defaults::MESSAGE_MAX_CHARS / 6) + 50
      long_prompt = ("Alpha " * repeats) + "\n\n" + ("Beta " * repeats)

      post "/v1/chat/messages",
           params: { message: long_prompt, room_id: room.id },
           headers: headers

      expect(response).to have_http_status(:accepted)
      expect(response_meta["messages"]).to be_an(Array)
      expect(response_meta["messages"].size).to be > 1
    end

    it "creates a message without queuing AI when ai is false" do
      chat_room = create(:chat_room, user: user)

      expect {
        post "/v1/chat/messages",
             params: { message: "Hello human", room_id: chat_room.id, ai: false },
             headers: headers
      }.not_to have_enqueued_job(Chat::ProcessMessageJob)

      expect(response).to have_http_status(:created)
      expect(response_data.dig("attributes", "content")).to eq("Hello human")
    end

    it "returns unprocessable_entity when content is blank" do
      post "/v1/chat/messages",
           params: { message: "", room_id: room.id },
           headers: headers

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it "returns unprocessable_entity when requested AI profile is disabled" do
      disabled_profile = create(:ai_profile, key: "disabled_chat", enabled: false)

      post "/v1/chat/messages",
           params: { message: "Hello AI", room_id: room.id, profile_key: disabled_profile.key },
           headers: headers

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe "GET /v1/chat/messages/:id" do
    it "returns message details" do
      message = create(:chat_message, room: room, content: "Test message")

      get "/v1/chat/messages/#{message.id}", headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.dig("attributes", "content")).to eq("Test message")
    end
  end

  describe "PATCH /v1/chat/messages/:id" do
    it "updates the message content" do
      message = create(:chat_message, room: room, content: "Old message")

      patch "/v1/chat/messages/#{message.id}",
            params: { content: "Updated message" },
            headers: headers

      expect(response).to have_http_status(:ok)
      expect(response_data.dig("attributes", "content")).to eq("Updated message")
      expect(message.reload.content).to eq("Updated message")
    end
  end

  describe "DELETE /v1/chat/messages/:id" do
    it "discards the message" do
      message = create(:chat_message, room: room)

      delete "/v1/chat/messages/#{message.id}", headers: headers

      expect(response).to have_http_status(:ok)
      expect(Chat::Message.kept.where(id: message.id)).not_to exist
    end
  end

  describe "DELETE /v1/chat/messages/destroy_all" do
    it "clears all messages from the room" do
      create_list(:chat_message, 4, room: room)

      delete "/v1/chat/messages/destroy_all", params: { room_id: room.id }, headers: headers

      expect(response).to have_http_status(:ok)
      expect(room.messages.count).to eq(0)
    end
  end

  describe "GET /v1/chat/presets" do
    it "returns enabled non-chat slash presets for regular users" do
      get "/v1/chat/presets", headers: headers

      expect(response).to have_http_status(:ok)
      keys = response_data.map { |entry| entry["key"] }
      expect(keys).to include(AiConstants::ProfileKey::SUMMARIZE, AiConstants::ProfileKey::TRANSLATE, AiConstants::ProfileKey::ANALYZE)
      expect(keys).not_to include(AiConstants::ProfileKey::CHAT)
      expect(response_data.first).to include("key", "name", "command", "description")
    end
  end

  describe "POST /v1/chat/messages with asset_ids" do
    it "attaches owned unattached assets to the queued user message and resolves slash commands" do
      asset = create(
        :asset,
        type: AssetConstants::AssetType::GENERAL,
        format: AssetConstants::AssetFormat::DOC,
        created_by_id: user.id,
        assetable: nil
      )

      allow(Chat::ProcessMessageJob).to receive(:perform_later).and_return(instance_double(ActiveJob::Base, job_id: "job-1"))
      allow(SocketService::Client).to receive(:broadcast).and_return(true)

      post "/v1/chat/messages",
           params: {
             message: "/summarize please review this doc",
             room_id: room.id,
             asset_ids: [ asset.id ],
             locale: "en"
           },
           headers: headers

      expect(response).to have_http_status(:accepted)
      expect(response_meta["room"]).to be_present
      expect(asset.reload.assetable_type).to eq("Chat::Message")
      expect(asset.assetable_id).to eq(response_data["id"])
      expect(asset.type).to eq(AssetConstants::AssetType::ATTACHMENT)
      expect(Chat::Message.find(response_data["id"]).metadata.slash_command).to eq("summarize")
    end
  end
end
