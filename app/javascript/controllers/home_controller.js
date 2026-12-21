import { Controller } from "@hotwired/stimulus"

// El inicio de Paco: la píldora "Buscar en el diccionario" abre la búsqueda encima del inicio (con
// el fondo desenfocado), y "Cancelar" la cierra. Sin JS, la píldora es un enlace a /?focus=1, que llega
// abierta. El menú (☰) es un <dialog> en forma de hoja.
export default class extends Controller {
  static targets = ["menu"]

  openSearch(event) {
    event.preventDefault()
    this.element.classList.add("home--searching")
    const word = this.element.querySelector("#word")
    if (word) word.focus()
  }

  closeSearch(event) {
    event.preventDefault()
    this.element.classList.remove("home--searching")
  }

  clearWord() {
    const word = this.element.querySelector("#word")
    if (!word) return
    word.value = ""
    word.focus()
  }

  openMenu() {
    if (this.hasMenuTarget && this.menuTarget.showModal) this.menuTarget.showModal()
  }

  closeMenu() {
    if (this.hasMenuTarget) this.menuTarget.close()
  }

  // un toque fuera de la hoja (en el fondo del <dialog>) la cierra
  closeMenuOutside(event) {
    if (event.target === this.menuTarget) this.closeMenu()
  }
}
