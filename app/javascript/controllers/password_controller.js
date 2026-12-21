import { Controller } from "@hotwired/stimulus"

// "Mostrar" / "Ocultar" la contraseña (Paco, Bienvenida v4: Registro y Entrar)
export default class extends Controller {
  static targets = ["input", "button"]

  toggle() {
    const show = this.inputTarget.type === "password"
    this.inputTarget.type = show ? "text" : "password"
    this.buttonTarget.textContent = show ? this.buttonTarget.dataset.hide : this.buttonTarget.dataset.show
  }
}
