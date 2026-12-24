import { Controller } from "@hotwired/stimulus"

// "Invitar también a mi amigo a Coco" (shared_definitions/show, solo admins): al marcarla se crea
// una invitación nueva (POST, vuelve con ?i=); al desmarcarla se vuelve al link sin invitación.
export default class extends Controller {
  static targets = ["form"]
  static values = { plainUrl: String }

  toggle(event) {
    if (event.target.checked) {
      this.formTarget.requestSubmit()
    } else {
      window.Turbo.visit(this.plainUrlValue)
    }
  }
}
