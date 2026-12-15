const output = document.querySelector('#status');
const excluded = document.querySelector('#excluded');
const labels = {
  disabled: 'Сбор выключен.', unknown: 'Ожидаю вкладку.', inactive: 'Окно браузера не активно.',
  unavailable: 'Источник недоступен.', noAccess: 'Доступ к вкладкам отозван.',
  navigating: 'Переход между страницами.', unsupported: 'Эта страница не учитывается.',
  excluded: 'Домен исключён.', superseded: 'Состояние меняется — откройте пробу снова.'
};
function render(response) {
  if (response.error) {
    output.textContent = response.error === 'invalidDomain'
      ? 'Укажите только домены через запятую, без URL и путей.' : 'Источник недоступен.';
    return;
  }
  const value = response.snapshot;
  output.textContent = value?.status === 'domain'
    ? `Домен: ${value.domain}` : labels[value?.status] ?? 'Источник недоступен.';
}
async function send(message) {
  try { render(await chrome.runtime.sendMessage(message)); }
  catch { output.textContent = 'Источник недоступен.'; }
}
document.querySelector('#enable').addEventListener('click', async () => {
  // request() is directly in the user gesture; installation alone never enables collection.
  try {
    const allowed = await chrome.permissions.request({permissions: ['tabs']});
    if (!allowed) { output.textContent = 'Доступ не предоставлен. Сбор не включён.'; return; }
    await send({type: 'configure', enabled: true, excludedText: excluded.value});
  } catch { output.textContent = 'Источник недоступен.'; }
});
document.querySelector('#stop').addEventListener('click', async () => {
  await send({type: 'configure', enabled: false});
  try { await chrome.permissions.remove({permissions: ['tabs']}); } catch { /* Collection remains disabled. */ }
});
const {settings} = await chrome.storage.session.get('settings');
excluded.value = settings?.excluded?.join(', ') ?? '';
await send({type: 'refresh'});
chrome.storage.onChanged.addListener((changes, area) => {
  if (area === 'session' && changes.snapshot?.newValue) render({snapshot: changes.snapshot.newValue});
});
