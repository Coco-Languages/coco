module RequestSpecHelper
  def json
    JSON.parse(response.body, symbolize_names: true)
  end

  def valid_headers
    { "Authorization" => "Bearer #{ApiToken.issue(user)}" }
  end
end
