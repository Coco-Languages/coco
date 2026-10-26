import { Controller } from "@hotwired/stimulus"

// Un aviso que se cierra con la ×, o solo a los 6 s.
export default class extends Controller {
  connect() {
    this.timer = setTimeout(() => this.close(), 6000)
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  close() {
    this.element.remove()
  }
}
