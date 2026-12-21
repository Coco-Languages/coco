// language_map_controller.js: el selector de «Tu mapa del idioma» muestra la banda elegida.
import { test } from "node:test"
import assert from "node:assert/strict"
import { register } from "node:module"

register("./stubs/loader.mjs", import.meta.url)
const { default: LanguageMapController } = await import("../../app/javascript/controllers/language_map_controller.js")

test("elegir un nivel muestra solo esa banda y cambia el chip", () => {
  const bands = [1, 2, 3].map((n) => ({ dataset: { level: String(n) }, hidden: n !== 2 }))
  const c = new LanguageMapController({})
  c.bandTargets = bands
  c.chipTarget = { textContent: "Nivel 2" }
  c.selectTarget = { selectedOptions: [{ value: "3", dataset: { short: "Nivel 3" } }] }
  c.show()
  assert.deepEqual(bands.map((b) => b.hidden), [true, true, false])
  assert.equal(c.chipTarget.textContent, "Nivel 3")
})

test("la rejilla compartida se esconde en la banda 10 y vuelve en las demás", () => {
  const bands = [9, 10].map((n) => ({ dataset: { level: String(n), dots: String(n !== 10) }, hidden: n !== 9 }))
  const c = new LanguageMapController({})
  c.bandTargets = bands
  c.chipTarget = { textContent: "" }
  c.hasGridTarget = true
  c.gridTarget = { hidden: false }
  c.selectTarget = { selectedOptions: [{ value: "10", dataset: { short: "Nivel 10" } }] }
  c.show()
  assert.equal(c.gridTarget.hidden, true)
  c.selectTarget = { selectedOptions: [{ value: "9", dataset: { short: "Nivel 9" } }] }
  c.show()
  assert.equal(c.gridTarget.hidden, false)
})
