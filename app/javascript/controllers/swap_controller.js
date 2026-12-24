import { Controller } from "@hotwired/stimulus"

// Compartir una definición: intercambia "Mi amigo habla" y "Y está aprendiendo" (shared_definitions/new).
export default class extends Controller {
  static targets = ["first", "second"]

  swap() {
    [this.firstTarget.value, this.secondTarget.value] = [this.secondTarget.value, this.firstTarget.value]
  }
}
