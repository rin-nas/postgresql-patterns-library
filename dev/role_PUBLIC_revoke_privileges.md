# Отзываем привилегии у псевдо роли PUBLIC

## Проблема

Существует групповая псевдороль [`PUBLIC`](https://postgrespro.ru/docs/postgresql/current/ddl-priv), которая неявно включает в себя все остальные роли.
Это означает, что все роли по умолчанию будут иметь привилегии, наследуемые от `PUBLIC`.
Если выдать какие-либо привилегии роли `PUBLIC`, эти привилегии получат вообще все роли.

Роль `PUBLIC` по умолчанию имеет следующие привилегии:

**для всех баз данных:**
* `CONNECT` — это означает что любая созданная роль сможет подключаться к базам данных (не путайте с привилегией `LOGIN`);
* `TEMPORARY` — любая созданная роль сможет создавать временные объекты во всех база данных и объекты эти могут быть любого размера;

**для схемы public:**
* `CREATE` (создание объектов) — любая роль может создавать объекты в этой схеме (только для PostgreSQL ≤ v14);
* `USAGE` (доступ к объектам) — любая роль может использовать объекты в этой схеме;

**для схемы pg_catalog и information_schema:**
* `USAGE` (доступ к объектам) — любая роль может обращаться к таблицам системного каталога;

**для всех функций:**
* `EXECUTE` (выполнение) — любая роль может выполнять любую функцию. 
  Ещё нужны права `USAGE` на ту схему, в которой функция находится, и права к объектам к которым обращается функция.

Для увеличения безопасности у роли `PUBLIC` отбирают некоторые привилегии, чтобы отнять их у всех пользователей.

## Решение — отзываем у роли PUBLIC все привилегии

```sql
\connect {dbname}

-- отнимаем привилегии для уже созданных объектов
REVOKE ALL ON DATABASE {dbname} FROM PUBLIC; -- отнимаем привилегии CREATE, CONNECT, TEMPORARY
REVOKE ALL ON SCHEMA public FROM PUBLIC; -- отнимаем привилегии CREATE, USAGE (применимо к текущей БД!)
REVOKE ALL ON ALL TABLES    IN SCHEMA public FROM PUBLIC; -- and VIEWS too
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM PUBLIC;
REVOKE ALL ON ALL ROUTINES  IN SCHEMA public FROM PUBLIC; -- ROUTINES = FUNCTIONS = PROCEDURES

-- отнимаем привилегии для создаваемых объектов в будущем (применимо к текущей БД!)
alter default privileges revoke all on tables from PUBLIC;
alter default privileges revoke all on sequences from PUBLIC;
alter default privileges revoke all on routines from PUBLIC;
alter default privileges revoke all on types from PUBLIC;
alter default privileges revoke all on schemas from PUBLIC;

-- смотрим на изменённые привилегии по умолчанию (“describe default privileges”)
\ddp
```

Выдаём привилегии только конкретным групповым ролям (TODO)
```sql
GRANT CREATE ON SCHEMA public TO app_owner_role;
```

## Ссылки по теме безопасности

Видео
1. [Как минимизировать угрозы в PostgreSQL со стороны суперпользователя](https://rutube.ru/video/c57d613a8d9cef8fef4c94a4ff511e6d/) (Андрей Гусаков)
1. [Ограничение доступа привилегированных пользователей к данным](https://rutube.ru/video/76f119043f31731650bed08e81e5a645/) (Андрей Гусаков)
1. [Как снизить риски раскрытия конфиденциальной информации](https://rutube.ru/video/c315fcd840291b6da7f7eed2a07d5292/) (Маскирование данных СУБД) (Андрей Гусаков)
