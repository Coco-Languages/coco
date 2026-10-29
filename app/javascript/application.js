// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import { Turbo } from "@hotwired/turbo-rails"
import "controllers"

// <turbo-stream action="visit" url="...">: el final de la búsqueda en dos tiempos (SearchStreamsController)
Turbo.StreamActions.visit = function () {
  Turbo.visit(this.getAttribute("url"))
}
