# Un error de JavaScript de la extensión (coco-extension), reportado por POST /api/v1/client_errors.
# Es una excepción de Ruby solo para que Sentry la agrupe y la muestre como las del servidor: el
# stack de JS se traduce a líneas "archivo.js:línea:in `función'".
class ExtensionError < StandardError
  # "    at renderResult (chrome-extension://<id>/render.js:120:15)" o "at chrome-extension://<id>/content.js:5:3"
  JS_FRAME = %r{\A\s*at\s+(?:(?<fn>.+?)\s+\()?(?:chrome-extension://[^/]+/)?(?<file>[^\s()]+?):(?<line>\d+)(?::\d+)?\)?\s*\z}

  def self.build(message, stack)
    error = new(message.to_s.strip.presence&.truncate(1000) || "Error sin mensaje")
    frames = stack.to_s.lines.filter_map do |line|
      m = JS_FRAME.match(line)
      "#{m[:file]}:#{m[:line]}:in `#{m[:fn] || '<anónima>'}'" if m
    end
    error.set_backtrace(frames.first(50))
    error
  end
end
