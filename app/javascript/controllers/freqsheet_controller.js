import { Controller } from "@hotwired/stimulus"

// Mi lista: tocar la píldora de frecuencia abre una hoja con su explicación (BottomSheet de Paco).
// Una sola hoja para toda la lista; los textos llegan como params del botón tocado.
export default class extends Controller {
  static targets = ["dialog", "title", "term", "explain"]

  open({ params }) {
    this.titleTarget.textContent = params.title
    this.termTarget.textContent = params.term
    this.explainTarget.textContent = params.explain
    if (this.dialogTarget.showModal) this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  // un toque fuera de la hoja (en el fondo del <dialog>) la cierra
  closeOutside(event) {
    if (event.target === this.dialogTarget) this.close()
  }
}
