#!/usr/bin/env node
// npm-обёртка: npm i -g aistack → команда aistack
// Сама установка сервера — через install.sh (нужен root).
const { spawn } = require('child_process');

const args = process.argv.slice(2);

if (args[0] === 'install') {
  const { execSync } = require('child_process');
  const url = 'https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh';
  console.log('AI-Stack: установка на сервер (нужен root)');
  try {
    execSync(`curl -fsSL ${url} | bash`, { stdio: 'inherit' });
  } catch (e) { process.exit(e.status || 1); }
} else {
  // проксируем в локальный бинарь, если установлен
  const p = spawn('/usr/local/bin/aistack', args, { stdio: 'inherit' });
  p.on('error', () => {
    console.error('AI-Stack не установлен на этом сервере.');
    console.error('Установка: npx aistack install');
    process.exit(1);
  });
  p.on('exit', c => process.exit(c || 0));
}
