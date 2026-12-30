import assert from "node:assert/strict";

export function checkInstallTargets(targets, page) {
  const repository = "https://github.com/mneves75/sussurro";
  assert.equal(targets.install, new URL("#install", page).href);
  assert.equal(targets.source, repository);
  assert.equal(targets.clone, "git clone " + repository + ".git\ncd sussurro");
  assert.equal(targets.banner, "app-id=6846757434");
}

export function checkFilmTarget(target, page, film, lang) {
  const path = "./assets/filmes/sussurro-" + film + "-" + lang + ".mp4";
  assert.equal(target, new URL(path, page).href);
}
