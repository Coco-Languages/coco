# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc
]

# Lo que el usuario busca y lee no va a los logs (revisión de Michael a coco#90): la palabra, su
# oración (context, context_sentence) y los textos pegados (body). Puede ser un chat privado.
Rails.application.config.filter_parameters += [ :word, :context, :body ]
# El texto de una carta, y la revisión de una carta propia, que lo repite (params exactos: "back" suelto
# taparía también "feedback").
Rails.application.config.filter_parameters += [ /\A(front|back|hint|note|note_was|extra|revision)\z/ ]
# ?i= y ?d=: los tokens de una invitación y de una definición compartida (el link es la llave).
Rails.application.config.filter_parameters += [ /\A[id]\z/ ]
