const vscode = require('vscode');

const PRESETS = [
  { label: '$(color-mode) IDE Theme Default', description: 'Match active theme', text: '', bg: '' },
  { label: '$(symbol-color) Open Visual Color Picker...', description: 'Graphical color wheel', picker: true },
  { label: '$(flame) Cloudflare Orange', description: '#ffffff on #f38020', text: '#ffffff', bg: '#f38020' },
  { label: '$(alert) Warning Amber', description: '#1e1e1e on #d97706', text: '#1e1e1e', bg: '#d97706' },
  { label: '$(error) Danger Red', description: '#ffffff on #dc2626', text: '#ffffff', bg: '#dc2626' },
  { label: '$(shield) Ocean Blue', description: '#ffffff on #2563eb', text: '#ffffff', bg: '#2563eb' },
  { label: '$(check) Emerald Green', description: '#ffffff on #16a34a', text: '#ffffff', bg: '#16a34a' }
];

const getSetting = (k, fb) => {
  const c = vscode.workspace.getConfiguration('cfLogout'), i = c.inspect(k);
  const v = i && (i.globalValue ?? i.workspaceValue ?? i.defaultValue);
  return v !== undefined && v !== null ? v : (c.get(k) ?? fb);
};

const isHex = (v) => typeof v === 'string' && /^#([0-9a-fA-F]{3,4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(v.trim());

async function promptDomain() {
  const inp = await vscode.window.showInputBox({
    prompt: 'Enter vscode-server domain',
    placeHolder: 'https://example.com',
    value: String(getSetting('domain', '')).trim()
  });
  if (inp === undefined) return null;
  await vscode.workspace.getConfiguration('cfLogout').update('domain', inp.trim(), vscode.ConfigurationTarget.Global);
  return inp.trim();
}

function openPicker(ctx) {
  const p = vscode.window.createWebviewPanel('cfPicker', 'CF Logout Button Colors', vscode.ViewColumn.One, { enableScripts: true });
  const t = isHex(getSetting('textColor', '')) ? String(getSetting('textColor', '#ffffff')).trim().slice(0, 7) : '#ffffff';
  const b = isHex(getSetting('backgroundColor', '')) ? String(getSetting('backgroundColor', '#f38020')).trim().slice(0, 7) : '#f38020';
  const sA = 'background:var(--vscode-button-background);color:var(--vscode-button-foreground);border:1px solid var(--vscode-button-border,transparent);padding:6px 14px;border-radius:2px;cursor:pointer;font-family:inherit';
  const sR = 'background:var(--vscode-button-secondaryBackground);color:var(--vscode-button-secondaryForeground);border:1px solid var(--vscode-button-border,transparent);padding:6px 14px;border-radius:2px;cursor:pointer;font-family:inherit';
  p.webview.html = `<body style="font-family:var(--vscode-font-family);color:var(--vscode-foreground);padding:20px"><h3>CF Logout Colors</h3><p><input type="color" id="b" value="${b}"> Background (<span id="bh">${b}</span>)</p><p><input type="color" id="t" value="${t}"> Text/Icon (<span id="th">${t}</span>)</p><button id="a" style="${sA}">Apply</button> <button id="r" style="${sR}">Reset to Theme</button><script>const v=acquireVsCodeApi(),b=document.getElementById('b'),t=document.getElementById('t');b.oninput=()=>document.getElementById('bh').textContent=b.value;t.oninput=()=>document.getElementById('th').textContent=t.value;document.getElementById('a').onclick=()=>v.postMessage({m:'a',b:b.value,t:t.value});document.getElementById('r').onclick=()=>v.postMessage({m:'r'});</script></body>`;
  p.webview.onDidReceiveMessage(async (msg) => {
    const c = vscode.workspace.getConfiguration('cfLogout');
    await c.update('backgroundColor', msg.m === 'a' ? msg.b : '', vscode.ConfigurationTarget.Global);
    await c.update('textColor', msg.m === 'a' ? msg.t : '', vscode.ConfigurationTarget.Global);
  }, null, ctx.subscriptions);
}

async function performLogout(mode) {
  let d = String(getSetting('domain', '')).trim() || await promptDomain();
  if (!d) return;
  const base = (d.startsWith('http') ? d : 'https://' + d).replace(/\/+$/, '');
  const isSession = mode === 'session';
  const label = isSession ? 'code-server session' : 'Cloudflare Access';
  const path = isSession ? '/logout' : '/cdn-cgi/access/logout';

  if (getSetting('confirmLogout', true)) {
    const ans = await vscode.window.showWarningMessage(
      `Log out of ${label} on ${base}?`,
      { modal: true },
      'Log Out'
    );
    if (ans !== 'Log Out') return;
  }
  vscode.env.openExternal(vscode.Uri.parse(`${base}${path}`));
}

function activate(context) {
  const item = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, -1000);
  item.command = 'cf-logout.logout';

  const sync = async () => {
    item.text = String(getSetting('buttonText', '$(sign-out) CF Logout')).trim() || '$(sign-out) CF Logout';
    const d = String(getSetting('domain', '')).trim();
    const defAct = String(getSetting('defaultAction', 'cloudflare'));
    const modeDesc = defAct === 'session' ? 'code-server session' : (defAct === 'ask' ? 'choose logout scope' : 'Cloudflare Access');
    item.tooltip = d
      ? `Click: Log out of ${modeDesc} (${d}) | Ctrl+Alt+L: Log out of code-server session`
      : 'Log out (Click to set domain)';

    const rt = String(getSetting('textColor', '')).trim(), rb = String(getSetting('backgroundColor', '')).trim();
    item.color = isHex(rt) ? rt : undefined;
    const wb = vscode.workspace.getConfiguration('workbench'), cc = Object.assign({}, wb.get('colorCustomizations') || {});
    delete cc['statusBarItem.prominentBackground'];
    if (isHex(rb)) {
      item.backgroundColor = new vscode.ThemeColor('statusBarItem.warningBackground');
      cc['statusBarItem.warningBackground'] = rb;
      cc['statusBarItem.warningForeground'] = isHex(rt) ? rt : '#ffffff';
      await wb.update('colorCustomizations', cc, vscode.ConfigurationTarget.Global);
    } else {
      item.backgroundColor = undefined;
      if ('statusBarItem.warningBackground' in cc || 'statusBarItem.warningForeground' in cc) {
        delete cc['statusBarItem.warningBackground'];
        delete cc['statusBarItem.warningForeground'];
        await wb.update('colorCustomizations', cc, vscode.ConfigurationTarget.Global);
      }
    }
  };

  sync();
  item.show();

  const reg = (id, fn) => vscode.commands.registerCommand(id, fn);
  context.subscriptions.push(
    vscode.workspace.onDidChangeConfiguration((e) => e.affectsConfiguration('cfLogout') && sync()),
    reg('cf-logout.logout', async () => {
      const defAct = String(getSetting('defaultAction', 'cloudflare'));
      if (defAct === 'ask') {
        const pick = await vscode.window.showQuickPick(
          [
            { label: '$(lock) Log Out of code-server Session Only', mode: 'session' },
            { label: '$(cloud) Log Out of Cloudflare Access', mode: 'cloudflare' }
          ],
          { placeHolder: 'Select logout scope' }
        );
        if (pick) await performLogout(pick.mode);
      } else {
        await performLogout(defAct);
      }
    }),
    reg('cf-logout.logoutCloudflare', () => performLogout('cloudflare')),
    reg('cf-logout.logoutSession', () => performLogout('session')),
    reg('cf-logout.setButtonText', async () => {
      const cur = String(getSetting('buttonText', '$(sign-out) CF Logout'));
      const inp = await vscode.window.showInputBox({ prompt: 'Button label (supports Codicons like $(sign-out))', value: cur });
      if (inp !== undefined) await vscode.workspace.getConfiguration('cfLogout').update('buttonText', inp.trim() || '$(sign-out) CF Logout', vscode.ConfigurationTarget.Global);
    }),
    reg('cf-logout.setDomain', async () => { if (await promptDomain() !== null) sync(); }),
    reg('cf-logout.toggleConfirm', async () => {
      const n = !getSetting('confirmLogout', true);
      await vscode.workspace.getConfiguration('cfLogout').update('confirmLogout', n, vscode.ConfigurationTarget.Global);
      vscode.window.showInformationMessage(`Confirm logout: ${n ? 'ON' : 'OFF'}`);
    }),
    reg('cf-logout.choosePreset', async () => {
      const p = await vscode.window.showQuickPick(PRESETS);
      if (!p) return;
      if (p.picker) return openPicker(context);
      const c = vscode.workspace.getConfiguration('cfLogout');
      await c.update('textColor', p.text, vscode.ConfigurationTarget.Global);
      await c.update('backgroundColor', p.bg, vscode.ConfigurationTarget.Global);
    }),
    reg('cf-logout.openColorPicker', () => openPicker(context)),
    item
  );
}

exports.activate = activate;
