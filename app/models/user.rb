class User < ApplicationRecord
  # La contraseña vive en `encrypted_password` (columna de Devise en la app vieja). Es el mismo
  # hash bcrypt que usa has_secure_password, así que las contraseñas de siempre siguen sirviendo.
  alias_attribute :password_digest, :encrypted_password
  has_secure_password

  has_many :language_roles, dependent: :destroy

  normalizes :email, with: ->(email) { email.strip.downcase }

  def native_role
    language_roles.find(&:is_native)
  end

  # El rol sobre el que opera la V1 por defecto: el idioma activo de la cuenta.
  def active_role
    language_roles.find { |role| role.is_active && !role.is_native } ||
      language_roles.reject(&:is_native).first
  end
end
