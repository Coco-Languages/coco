# El JWT de la API, con la forma del que emitía devise-jwt en la app vieja (mismo algoritmo, mismos
# claims y el token en el header Authorization): es el contrato de la extensión.
# Secreto propio (JWT_SECRET), NO el de la app vieja: aquí los ids de usuario son otros, y un token
# viejo firmado con el mismo secreto entraría como otra persona.
module ApiToken
  ALG = "HS256".freeze
  # Un año, como la sesión web: la extensión no renueva el token, así que caduca un año después de entrar.
  EXPIRATION = 1.year

  def self.secret
    # En la vista previa de un PR, nunca el JWT_SECRET de producción: el token del usuario 1 de la
    # vista previa entraría en producción como el usuario 1 de verdad. Ni siquiera si llegara al ENV
    # (Coco::PRODUCTION_SECRETS ya lo borra): la llave al azar de la vista previa.
    return Rails.application.secret_key_base if Coco.preview?

    ENV["JWT_SECRET"].presence || Rails.application.secret_key_base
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
