'use strict';
if (location.search === '?problem') document.getElementById('problem').hidden = false;
const button = document.querySelector('button');
const label = button.textContent;
document.querySelector('form').addEventListener('submit', () => { button.disabled = true; button.textContent = 'Opening the test bank…'; });
// Coming back with the browser's Back button: ready to press again.
addEventListener('pageshow', () => { button.disabled = false; button.textContent = label; });
