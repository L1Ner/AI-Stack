# Настройка GitHub

Пошагово: от локального репозитория до подписанного релиза.

## 0. Предварительно

Проверь, что в репозитории нет секретов:

```bash
cd aistack
grep -rniE '(api[_-]?key|secret|token|password)[[:space:]]*[:=][[:space:]]*["'\'']?[A-Za-z0-9_-]{20,}' \
  --include='*.sh' --include='*.md' --include='*.yml' . | grep -v 'store:'
```

Пусто — хорошо.

## 1. Локальный git

```bash
cd aistack

git init -b main

git config user.name  "Твоё Имя"
git config user.email "you@example.com"

git add -A
git commit -m "aistack: каркас, doctor, поставка с проверкой подписи"
```

`.gitignore` уже исключает `dist/`, `releases/`, логи и `.DS_Store`.

## 2. Репозиторий на GitHub

Через веб:

1. github.com → **New repository**
2. Имя: `aistack`
3. Видимость: **Public** (если планируешь выкладывать) или **Private**
4. **Не** ставь галочки «Add README», «Add .gitignore», «Add license» —
   они уже есть
5. **Create repository**

Затем:

```bash
git remote add origin git@github.com:USERNAME/aistack.git
git push -u origin main
```

Если SSH не настроен — используй HTTPS:

```bash
git remote add origin https://github.com/USERNAME/aistack.git
git push -u origin main
```

## 3. Ключ minisign

Приватный ключ — только у тебя. Публичный — вшивается в `install.sh`.

```bash
brew install minisign          # macOS
# или: apt-get install -y minisign   (Linux)

mkdir -p ~/.minisign && chmod 700 ~/.minisign

minisign -G -p ~/.minisign/aistack.pub -s ~/.minisign/aistack.key
```

Спросит пароль. Задай надёжный и сохрани в менеджере паролей —
**восстановить его нельзя**.

Публичный ключ:

```bash
cat ~/.minisign/aistack.pub
```

Вставь его в `install.sh`:

```bash
MINISIGN_PUBKEY='untrusted comment: minisign public key ...
RWT...'
```

Проверь, что подпись работает локально:

```bash
scripts/release.sh 1.0.0 --key ~/.minisign/aistack.key
minisign -Vm dist/SHA256SUMS -p ~/.minisign/aistack.pub
```

## 4. Секрет для GitHub Actions

Actions должны уметь подписывать релиз. Приватный ключ передаётся
через секрет репозитория.

```bash
# содержимое защищённого файла ключа, целиком, включая первую строку
cat ~/.minisign/aistack.key | base64 | pbcopy   # macOS
```

GitHub → репозиторий → **Settings → Secrets and variables → Actions →
New repository secret**:

- Name: `MINISIGN_SECRET_KEY`
- Value: вставь **содержимое файла ключа** (не base64, если workflow
  ожидает plain text — см. ниже)

В нашем workflow ключ пишется как есть:

```yaml
printf '%s' "$MINISIGN_SECRET_KEY" > "$RUNNER_TEMP/aistack.key"
```

Значит в секрет кладётся **сырое содержимое** `aistack.key`.

Проверка после сохранения: секрет нельзя прочитать обратно, только
перезаписать. Если сомневаешься — перезапиши.

## 5. Первый релиз

```bash
git tag -a v1.0.0 -m "aistack 1.0.0"
git push origin v1.0.0
```

Тег `v*` запускает `.github/workflows/release.yml`:

1. ставит minisign
2. читает секрет
3. `scripts/release.sh 1.0.0 --key ...`
4. smoke-тест собранного
5. публикует `aistack.tar.gz`, `SHA256SUMS`, `SHA256SUMS.minisig`

Проверить: вкладка **Actions** → workflow `release`.

## 6. Проверка установки с GitHub

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/USERNAME/aistack/main/install.sh) \
  --url https://github.com/USERNAME/aistack/releases/latest/download
```

Ожидается:

```text
== проверка подписи ==
  ✓ подпись верна
== проверка контрольной суммы ==
  ✓ сумма совпадает
== установка ==
  ✓ дерево релиза цело
установлено: 1.0.0
```

Если `✗ ПОДПИСЬ НЕВЕРНА` — публичный ключ в `install.sh` не совпадает
с ключом, которым подписан релиз.

## 7. Обновление

```bash
aistack self update --url https://github.com/USERNAME/aistack/releases/latest/download
aistack self rollback    # если что-то пошло не так
```

## 8. Что ещё стоит сделать

| Шаг | Зачем |
|---|---|
| Добавить `LICENSE` | без лицензии код юридически «все права защищены» |
| Включить branch protection на `main` | запрет force-push |
| Включить Dependabot | обновления Actions |
| Добавить `SECURITY.md` | куда сообщать об уязвимостях |
| Добавить бейдж в README | статус CI |

## 9. Ротация ключа

Если приватный ключ скомпрометирован:

1. Сгенерируй новую пару.
2. Замени `MINISIGN_PUBKEY` в `install.sh`.
3. Обнови секрет `MINISIGN_SECRET_KEY`.
4. Выпусти новый релиз.
5. Старые релизы новым ключом не проверятся — это нормально,
   их надо переподписать или объявить устаревшими.

## 10. Частые проблемы

| Симптом | Причина |
|---|---|
| `remote: Permission denied` | не настроен SSH-ключ или нет прав на репозиторий |
| `Actions` не запускается | тег не начинается с `v` или workflow не в `main` |
| `✗ подпись не проверена` | секрет не задан или содержит лишние переводы строк |
| `✗ сумма не совпадает` | tarball пересобран после генерации `SHA256SUMS` |
| `bad substitution` в install.sh | запущен `sh` вместо `bash` |
