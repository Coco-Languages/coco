import { Controller } from "@hotwired/stimulus"

// "Invitar también a mi amigo a Coco" (shared_definitions/show, solo admins): al marcarla se crea
// una invitación (POST, vuelve con ?i=); "Generar otra invitación" crea otra para el siguiente
// amigo; al desmarcarla se vuelve al link sin invitación. Mientras tanto, Compartir y el link se
// apagan para no mandar el equivocado.
export default class extends Controller {
  static targets = ["form"]
  static values = { plainUrl: String }

  toggle(event) {
    this.busy()
    if (event.target.checked) {
      this.formTarget.requestSubmit()
    } else {
      window.Turbo.visit(this.plainUrlValue)
    }
  }

  another() {
    this.busy()
    this.formTarget.requestSubmit()
  }

  // Si salió bien llega la página nueva; si falló (sin conexión), todo vuelve a como estaba.
  finished(event) {
    if (event.detail.success) return

    this.lock(false)
    const check = this.element.querySelector("input[type=checkbox]")
    check.checked = check.defaultChecked
  }

  busy() {
    this.lock(true)
  }

  lock(on) {
    const bar = this.element.closest(".aidict-share-bar")
    bar.querySelectorAll("button, input").forEach((el) => { el.disabled = on })
    bar.setAttribute("aria-busy", on)
  }
}
