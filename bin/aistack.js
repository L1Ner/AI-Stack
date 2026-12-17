#!/usr/bin/env node
// npm-обёртка AI-Stack.
//   npm i -g @l1ner/aistack && aistack install   — установить на сервер (нужен root)
//   aistack <команда>                     — проксирует в /usr/local/bin/aistack
const { spawn, execSync } = require('child_process');
const fs = require('fs');

const args = process.argv.slice(2);
const INSTALL_URL = 'https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh';

if (args[0] === '--version' || args[0] === '-V') {
  console.log(require('../package.json').version);
  process.exit(0);
}

if (args[0] === 'install') {
  console.log('AI-Stack: установка на сервер (нужен root)');
  try {
    execSync(`curl -fsSL ${INSTALL_URL} | bash`, { stdio: 'inherit' });
  } catch (e) { process.exit(e.status || 1); }
  process.exit(0);
}

// ищем установленный бинарь
const candidates = ['/usr/local/bin/aistack', '/opt/aistack/current/aistack'];
const bin = candidates.find(p => { try { fs.accessSync(p, fs.constants.X_OK); return true; } catch { return false; } });

if (!bin) {
  console.error('AI-Stack не установлен на этом сервере.');
  console.error('Установка: sudo npx @l1ner/aistack install');
  process.exit(1);
}

const p = spawn(bin, args, { stdio: 'inherit' });
p.on('exit', c => process.exit(c || 0));
