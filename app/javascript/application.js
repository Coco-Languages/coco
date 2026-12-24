// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import { Turbo } from "@hotwired/turbo-rails"
import "controllers"

// <turbo-stream action="visit" url="..." visit-action="replace">: el final de la búsqueda en dos tiempos
// (SearchStreamsController). "replace" cuando la búsqueda arrancó sola, para que "atrás" vuelva al texto.
Turbo.StreamActions.visit = function () {
  Turbo.visit(this.getAttribute("url"), { action: this.getAttribute("visit-action") || "advance" })
}
