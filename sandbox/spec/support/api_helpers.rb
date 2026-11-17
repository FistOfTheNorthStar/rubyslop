module ApiHelpers
  def auth_headers(member)
    { "Authorization" => "Bearer #{member.api_token}" }
  end

  def json
    JSON.parse(response.body)
  end
end
RSpec.configure { |c| c.include ApiHelpers, type: :request }
