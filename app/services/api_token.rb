# El JWT de la API, compatible con el que emitía devise-jwt en la app vieja: mismo secreto
# (DEVISE_SECRET_KEY, o JWT_SECRET con el mismo valor), mismo algoritmo y mismos claims. Así la extensión sigue con su sesión
# aunque apunte a esta app, y los tokens de una app sirven en la otra mientras convivan.
module ApiToken
  ALG = "HS256".freeze
  EXPIRATION = 3.months

  def self.secret
    ENV["JWT_SECRET"].presence || ENV["DEVISE_SECRET_KEY"].presence || Rails.application.secret_key_base
  end

  def self.issue(user)
    now = Time.now.to_i
    payload = { "sub" => user.id.to_s, "scp" => "user", "aud" => nil,
                "iat" => now, "exp" => now + EXPIRATION.to_i, "jti" => SecureRandom.uuid }
    JWT.encode(payload, secret, ALG)
  end

  # Devuelve el User del token, o nil si no es válido, caducó o se revocó al cerrar sesión.
  def self.user_for(header)
    payload = decode(header)
    return nil if payload.nil? || payload["scp"] != "user"
    return nil if RevokedToken.exists?(jti: payload["jti"])

    User.find_by(id: payload["sub"])
  end

  def self.revoke(header)
    payload = decode(header)
    RevokedToken.find_or_create_by!(jti: payload["jti"], exp: Time.at(payload["exp"].to_i)) if payload
  end

  def self.decode(header)
    token = header.to_s.split(" ").last
    return nil if token.blank?

    JWT.decode(token, secret, true, algorithm: ALG, verify_jti: true)[0]
  rescue JWT::DecodeError
    nil
  end
end
