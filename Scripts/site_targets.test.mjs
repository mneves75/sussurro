import assert from "node:assert/strict";
import test from "node:test";
import { checkFilmTarget, checkInstallTargets } from "./site_targets.mjs";

const page = "https://mneves75.github.io/sussurro/";

test("install and clone actions point to this project", () => {
  const targets = {
    install: page + "#install",
    source: "https://github.com/mneves75/sussurro",
    clone: "git clone https://github.com/mneves75/sussurro.git\ncd sussurro",
    banner: "app-id=6846757434",
  };
  checkInstallTargets(targets, page);
  for (const key of Object.keys(targets)) {
    assert.throws(() => checkInstallTargets({ ...targets, [key]: targets[key] + "0" }, page), assert.AssertionError);
  }
});

test("fallback MP4 matches the selected film, locale and origin", () => {
  const url = page + "assets/filmes/sussurro-voo-pt-BR.mp4";
  checkFilmTarget(url, page, "voo", "pt-BR");
  for (const wrong of [url.replace("pt-BR", "en-US"), url.replace("voo", "festa"), url.replace(page, "https://example.org/")]) {
    assert.throws(() => checkFilmTarget(wrong, page, "voo", "pt-BR"), assert.AssertionError);
  }
});
