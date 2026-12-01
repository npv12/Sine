/**
 * @file Bridges Zen's standalone settings to Sine's existing preferences pane. This Source Code
 *   Form is subject to the terms of the Mozilla Public License, v. 2.0. If a copy of the MPL was
 *   not distributed with this file, You can obtain one at http://mozilla.org/MPL/2.0/.
 */

const utils = ChromeUtils.importESModule("chrome://userscripts/content/core/utils.sys.mjs").default;

const modsButton = document.querySelector('#zen-settings-links [data-action="open-mods"]');
if (modsButton) {
  delete modsButton.dataset.action;
  const label = modsButton.querySelector("span");
  delete label.dataset.l10nId;
  label.textContent = `${utils.brand.charAt(0).toUpperCase() + utils.brand.slice(1)} Mods`;
  modsButton.querySelector("img").src = "chrome://userscripts/content/assets/images/saturn.svg";
  modsButton.addEventListener("click", () => {
    window.openPreferences("paneSineMods");
    window.close();
  });
}
