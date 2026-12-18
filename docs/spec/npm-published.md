# npm-пакет опубликован

Дата: 2026-12-17.

## Итог

```text
npm:    @l1ner/aistack@0.12.3   (public, AGPL-3.0-or-later)
github: v0.12.3 — тот же коммит c2f5a52
```

## История имени

| Попытка | Результат |
|---|---|
| `aistack` | ❌ 403 — «too similar to existing package ai-stack» |
| `ai-stack` | занят (maintainer `ahmadawais`, 0.0.3) |
| **`@l1ner/aistack`** | ✅ опубликован |

npm сам подсказал scoped-вариант. Команда на сервере осталась `aistack`
(`bin.aistack`), меняется только имя пакета.

## Установка

```bash
npm i -g @l1ner/aistack
sudo aistack install
```

Или без npm:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/L1Ner/AI-Stack/main/install.sh)
```

## Проверено

```text
$ npm view @l1ner/aistack version
0.12.3

$ npm install -g --prefix /tmp/npm-inst @l1ner/aistack
added 1 package in 358ms
$ /tmp/npm-inst/bin/aistack --version
0.12.3

$ npx @l1ner/aistack --version
0.12.3
```

## 2FA

Публикация требует одноразовый код (режим auth-and-writes):

```bash
npm publish --access=public --otp=КОД
```

При публикации npm открыл ссылку подтверждения в браузере —
после неё пакет ушёл.

## Версия 0.0.0-stage

В registry у пакета две версии: `0.0.0-stage` и `0.12.3`.
`0.0.0-stage` — временный placeholder staged publishing от npm
(«Temporary package placeholder for staged publishing»), не наш.
`dist-tags.latest` указывает на `0.12.3`.

## Синхронизация GitHub-релиза

Тег `v0.12.3` изначально указывал на коммит до переименования в
`@l1ner/aistack` — релизный архив содержал старое имя.
Тег пересоздан на `c2f5a52`, CI пересобрал релиз.

Проверено: `package.json` в GitHub-релизе и в npm совпадают:
`name=@l1ner/aistack`, `version=0.12.3`, `bin.aistack`.

Подпись релиза: `Signature and comment signature verified`.

## E2E после синхронизации

```text
$ bash <(curl -fsSL .../install.sh)
rc=0
  ✓ minisign установлен, подпись верна
  ✓ сумма совпадает
  ✓ дерево релиза цело
установлено: 0.12.3
aistack 0.12.3
  audit: ИТОГ: 10 принципов проверено · нарушений нет
```


---

## Обновление 2026-12-18: опубликована 0.12.5

```text
npm:    @l1ner/aistack@0.12.5   (latest)
версии: 0.0.0-stage, 0.12.3, 0.12.5
```

Проверено:

```text
npm install -g --prefix /tmp/npm-inst2 @l1ner/aistack → added 1 package in 806ms
/tmp/npm-inst2/bin/aistack --version → 0.12.5
npm view @l1ner/aistack version → 0.12.5
```

README в пакете совпадает с GitHub (10699 байт), `bin.aistack` на месте,
`package.json` = `@l1ner/aistack@0.12.5`, license AGPL-3.0-or-later.

GitHub-релиз v0.12.5 — та же версия.
