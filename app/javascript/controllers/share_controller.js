import { Controller } from "@hotwired/stimulus"

// Compartir una definición (shared_definitions/show): la hoja de compartir del teléfono
// (WhatsApp, Mensajes...) y, donde no la hay (Chrome de escritorio), copiar el link.
export default class extends Controller {
  static targets = ["button"]
  static values = { url: String, title: String, copied: String }

  async share() {
    if (navigator.share) {
      try {
        await navigator.share({ title: this.titleValue, url: this.urlValue })
        return
      } catch (error) {
        if (error.name === "AbortError") return // la cerró sin compartir
      }
    }
    await this.copy()
  }

  async copy() {
    try {
      await navigator.clipboard.writeText(this.urlValue)
      this.buttonTarget.textContent = this.copiedValue
    } catch (error) {
      this.element.querySelector("input")?.select()
    }
  }

  select(event) {
    event.target.select()
  }
}
