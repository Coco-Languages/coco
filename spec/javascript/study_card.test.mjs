// La carta de Repasar: reveal_controller.js la voltea y hints_controller.js apaga las notas.
import { test } from "node:test"
import assert from "node:assert/strict"
import { register } from "node:module"

register("./stubs/loader.mjs", import.meta.url)
const { default: RevealController } = await import("../../app/javascript/controllers/reveal_controller.js")
const { default: HintsController } = await import("../../app/javascript/controllers/hints_controller.js")

globalThis.window = { visualViewport: { offsetTop: 0 } }

function card(value, top = 100) {
  const c = new RevealController({})
  const classes = new Set()
  c.cardTarget = { classList: classes, getBoundingClientRect: () => ({ top }), scrollIntoView() { this.scrolled = true } }
  c.frontTarget = { inert: false }
  c.backTarget = { inert: true, focus() { this.focused = true } }
  c.answerTarget = { value }
  c.yoursTarget = { hidden: true }
  c.typedTarget = { textContent: "" }
  c.gradesTarget = { hidden: true }
  c.show({ preventDefault() {} })
  return { c, classes }
}

test("ver respuesta voltea la carta, saca las notas y muestra lo que escribiste", () => {
  const { c, classes } = card("  salir ")
  assert.ok(classes.has("is-flipped"))
  assert.deepEqual([c.frontTarget.inert, c.backTarget.inert, c.backTarget.focused], [true, false, true])
  assert.equal(c.gradesTarget.hidden, false)
  assert.equal(c.yoursTarget.hidden, false)
  assert.equal(c.typedTarget.textContent, "salir")
})

test("escribir es opcional: sin texto también se voltea, sin «Escribiste»", () => {
  const { c, classes } = card("  ")
  assert.ok(classes.has("is-flipped"))
  assert.equal(c.yoursTarget.hidden, true)
})

test("solo se desplaza si el tope de la carta quedó fuera de la pantalla", () => {
  assert.equal(card("", 100).c.cardTarget.scrolled, undefined)
  assert.equal(card("", -200).c.cardTarget.scrolled, true)
})

test("cada pista apaga las notas que ya no valen; en la última, el botón se apaga", () => {
  const input = { value: "0" }
  const grades = ["wrong", "hard", "good", "easy"].map((quality) => ({ dataset: { quality }, disabled: false }))
  const c = new HintsController({ querySelectorAll: (s) => (s.startsWith("input") ? [input] : grades) })
  c.itemTargets = [
    { hidden: true, dataset: { qualities: "wrong hard good", notice: "no fue fácil" } },
    { hidden: true, dataset: { qualities: "wrong hard", notice: "la oración" } }
  ]
  c.buttonTarget = { disabled: false }
  c.labelTarget = {}
  c.noticeTarget = { hidden: true }
  c.noticeTextTarget = {}
  c.moreValue = "Otra pista"

  c.next()
  assert.deepEqual(grades.map((g) => g.disabled), [false, false, false, true])
  assert.deepEqual([c.labelTarget.textContent, c.buttonTarget.disabled], ["Otra pista", false])
  c.next()
  assert.deepEqual(grades.map((g) => g.disabled), [false, false, true, true])
  assert.deepEqual([c.buttonTarget.disabled, input.value, c.noticeTextTarget.textContent], [true, 2, "la oración"])
})
