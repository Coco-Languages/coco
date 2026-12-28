import { Controller } from "@hotwired/stimulus"

// Compartir una definición (shared_definitions/show, en toda la página de quien comparte: la casilla
// de invitar va arriba y el botón fijo abajo): la hoja de compartir del teléfono (WhatsApp, Mensajes...) y, donde no la
// hay (Chrome de escritorio), copiar el link. En la vista previa de una entrada tuya (createUrl) el
// link todavía no existe: el toque lo crea primero (POST). iOS puede negarse a abrir la hoja después
// de esa espera: entonces queda listo y el segundo toque la abre.
export default class extends Controller {
  static targets = ["button", "invite", "link", "again", "failed"]
  static values = { url: String, createUrl: String, title: String, copied: String }

  async share() {
    if (this.createUrlValue && !this.ready) {
      if (!(await this.create())) return
    }
    this.ready = false
    this.againTarget.hidden = true // el segundo toque ya abre la hoja: el aviso sobra
    // el link, por si la hoja no abre o hay que copiarlo a mano (va en la barra fija, oculto hasta ahora)
    this.linkTarget.value = this.urlValue
    this.linkTarget.hidden = false
    if (navigator.share) {
      try {
        await navigator.share({ title: this.titleValue, url: this.urlValue })
        return
      } catch (error) {
        if (error.name === "AbortError") return // la cerró sin compartir
        if (error.name === "NotAllowedError" && this.createUrlValue) {
          this.ready = true
          this.againTarget.hidden = false
          return
        }
      }
    }
    await this.copy()
  }

  async create() {
    this.lock(true)
    this.failedTarget.hidden = true
    this.againTarget.hidden = true
    try {
      const body = new URLSearchParams(this.hasInviteTarget && this.inviteTarget.checked ? { invitar: "1" } : {})
      const response = await fetch(this.createUrlValue, {
        method: "POST", body,
        headers: { Accept: "application/json", "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content }
      })
      if (!response.ok) throw new Error(response.status)
      this.urlValue = (await response.json()).url
      return true
    } catch (error) {
      this.failedTarget.hidden = false
      return false
    } finally {
      this.lock(false)
    }
  }

  // también la casilla: cambiarla a medio camino compartiría un link distinto del que se ve
  lock(on) {
    this.buttonTarget.disabled = on
    if (this.hasInviteTarget) this.inviteTarget.disabled = on
  }

  // cambiar "invitar" pide otro link
  reset() {
    this.ready = false
    this.againTarget.hidden = true
    this.linkTarget.hidden = true
  }

  async copy() {
    try {
      await navigator.clipboard.writeText(this.urlValue)
      this.buttonTarget.textContent = this.copiedValue
    } catch (error) {
      this.linkTarget.select()
    }
  }

  select(event) {
    event.target.select()
  }
}
