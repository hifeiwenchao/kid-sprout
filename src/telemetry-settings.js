export function mountTelemetrySettings(container, reports) {
  const controls = document.createElement('section');
  controls.className = 'report-settings';
  controls.setAttribute('aria-label', '帮助改进萌呀');
  controls.innerHTML = `
    <h3>帮助改进萌呀</h3>
    <p>默认关闭，家长可以分别开启，不影响学习。</p>
    <label><span>启动统计<small>了解安装量和启动次数</small></span>
      <input type="checkbox" role="switch" aria-label="启动统计" name="startup"></label>
    <label><span>异常日志<small>发送预设的错误类别，帮助修复故障</small></span>
      <input type="checkbox" role="switch" aria-label="异常日志" name="diagnostics"></label>
    <p>两项都会向开发者的 www.feiwenchao.com 发送随机安装和事件编号、应用标识、版本、网页渠道和时间，不含学习记录或画作。关闭后清除相应待发记录。异常在本机最多暂存 7 天，服务端明细保留 30 天，安装记录、每日活跃和故障汇总长期保留。</p>
    <form hidden>
      <label for="report-answer"></label>
      <input id="report-answer" type="text" inputmode="numeric" autocomplete="off" maxlength="3" placeholder="输入答案" required>
      <button type="submit">家长确认开启</button>
      <button type="button">取消</button>
    </form>
    <p role="status" aria-live="polite"></p>`;
  container.before(controls);
  const form = controls.querySelector('form');
  const answer = form.querySelector('input');
  const status = controls.querySelector('[role="status"]');
  const switches = controls.querySelectorAll('[role="switch"]');
  let pending = null, expected;
  function refresh() {
    const state = reports.settings();
    for (const input of switches) input.checked = state[input.name];
  }
  function cancel() {
    form.hidden = true;
    answer.value = '';
    status.textContent = '';
    pending?.focus();
    pending = null;
  }
  async function change(input, value) {
    cancel();
    for (const control of switches) control.disabled = true;
    const saved = await reports.setConsent(input.name, value);
    refresh();
    for (const control of switches) control.disabled = false;
    status.textContent = saved ? input.getAttribute('aria-label') + (value ? '已开启' : '已关闭')
      : '无法保存设置，请检查浏览器存储权限和安全连接。';
    if (controls.isConnected && controls.closest('dialog[open]')) input.focus();
  }
  for (const input of switches) {
    input.onchange = () => {
      if (!input.checked) return change(input, false);
      input.checked = false;
      pending = input;
      const a = 12 + Math.floor(Math.random() * 8), b = 7 + Math.floor(Math.random() * 8);
      expected = a + b;
      status.textContent = '';
      form.querySelector('label').textContent = `请家长确认开启「${input.getAttribute('aria-label')}」：${a} + ${b} = ?`;
      answer.value = '';
      form.hidden = false;
      answer.focus();
    };
  }
  form.onsubmit = event => {
    event.preventDefault();
    if (!pending) return;
    if (answer.value.trim() === String(expected)) change(pending, true);
    else {
      status.textContent = '答案不对，请家长再算一算。';
      answer.select();
    }
  };
  form.querySelector('[type="button"]').onclick = cancel;
  refresh();
  window.addEventListener('storage', refresh);
  return () => window.removeEventListener('storage', refresh);
}
