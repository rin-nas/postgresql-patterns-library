/*
Базовый алгоритм Флавиу Кристиана (1989) для обмена временными метками для синхронизации времени между двумя узлами (клиентом и сервером)
основан на измерении задержки сети и вычислении смещения часов (алгоритм NTP / PTP).

Шаги обмена сообщениями:
В процессе участвуют Клиент (инициатор) и Сервер (эталон времени). Обмен состоит из фиксации четырех временных меток:
1. Отправка запроса T1: Клиент фиксирует время по своим часам и отправляет запрос серверу.
2. Получение запроса T2: Сервер получает пакет и фиксирует время прибытия по своим часам.
3. Отправка ответа T3: Сервер фиксирует время отправки ответа и передает клиенту пакет, содержащий метки T2 и T3.
4. Получение ответа T4: Клиент получает ответ и фиксирует время по своим часам.

Формулы расчёта:

На основе полученных четырех меток клиент вычисляет два ключевых параметра:
• Задержка передачи туда и обратно (Round-Trip Delay):
  latency = T4 - T1 - T3 - T2
  (Из общего времени ожидания вычитается время, которое сервер потратил на обработку запроса).
• Смещение часов (Clock Offset):
  time_diff = ( (T2 - T1) + (T3 - T4) ) /2
  (Показывает, насколько часы клиента отстают или спешат относительно часов сервера).

Допущения:
Главное условие точности:
алгоритм предполагает, что время доставки пакета от клиента к серверу равно времени доставки от сервера к клиенту (симметричность маршрута).
Если в сети есть асимметрия задержек, возникает погрешность, равная половине разницы этих задержек.
*/

CREATE EXTENSION IF NOT EXISTS dblink SCHEMA public;

drop function if exists public.ping(connection_str text);

create function public.ping(
    connection_str text,  -- строка подключения к удалённому серверу
    remote_addr out inet, -- для подключения по хосту узнаём его IP
    latency     out interval, -- задержка (длительность отправки пакета туда и обратно)
    time_diff   out interval, -- разница во времени между локальным и удалённым сервером
    local_duration  out interval, -- длительность выполнения локального запроса (T4 - T1)
    remote_duration out interval  -- длительность выполнения удалённого запроса (T3 - T2)
)
    returns record
    volatile -- !!!
    returns null on null input
    parallel safe
    SECURITY DEFINER -- due dblink() restriction reason: avoid pass password in connection string, read it from file "~/.pgpass"
    language plpgsql
    set search_path = 'pg_catalog, pg_temp' -- prevent SQL injection and privilege escalation attacks
as $func$
declare
    exception_sqlstate   text;
    exception_message    text;
    exception_detail     text;
    exception_hint       text;
    exception_constraint text;
    exception_schema     text;
    exception_table      text;
    exception_column     text;
    exception_datatype   text;
    exception_context    text;
begin
    with p as (
        select *,
               clock_timestamp() as local_connection_end
        from clock_timestamp() as t(local_connection_start),
             public.dblink(  -- в случае недоступности сетевого соединения dblink() возвратит ошибку
                   ping.connection_str,
                   $sql$
                       select
                           inet_server_addr() as remote_addr,
                           a.backend_start    as remote_connection_start,
                           clock_timestamp()  as remote_connection_end
                       from pg_stat_activity as a
                       where a.pid = pg_backend_pid()
                   $sql$,
                   true --fail_on_error, это работает только при ошибках выполнения SQL запроса
        ) as s (remote_addr             inet,
                remote_connection_start timestamptz,
                remote_connection_end   timestamptz
               )
    )
    select p.remote_addr,
           d1.local_duration - d2.remote_duration as latency,
           ( (p.remote_connection_start/*T2*/ - p.local_connection_start/*T1*/) +
             (p.remote_connection_end/*T3*/   - p.local_connection_end/*T4*/) ) / 2 as time_diff,
           d1.local_duration,
           d2.remote_duration
    into   ping.remote_addr, ping.latency, ping.time_diff, ping.local_duration, ping.remote_duration
    from p,
         coalesce(p.local_connection_end/*T4*/ - p.local_connection_start/*T1*/)   as d1(local_duration),
         coalesce(p.remote_connection_end/*T3*/ - p.remote_connection_start/*T2*/) as d2(remote_duration);
exception
    -- перехватываем любые исключения уровня SQL и dblink (неверный пароль, неизвестный хост, отказ в соединении, ошибки синтаксиса или прав)
    -- https://www.postgrespro.ru/docs/postgresql/current/errcodes-appendix
    when others then
        -- https://www.postgrespro.ru/docs/postgresql/current/plpgsql-control-structures
        GET STACKED DIAGNOSTICS
            exception_sqlstate   := RETURNED_SQLSTATE,
            exception_message    := MESSAGE_TEXT,
            exception_detail     := PG_EXCEPTION_DETAIL,
            exception_hint       := PG_EXCEPTION_HINT,
            exception_constraint := CONSTRAINT_NAME,
            exception_schema     := SCHEMA_NAME,
            exception_table      := TABLE_NAME,
            exception_column     := COLUMN_NAME,
            exception_datatype   := PG_DATATYPE_NAME,
            exception_context    := PG_EXCEPTION_CONTEXT;

        -- превращаем raise error (выполнение запроса прерывается с ошибкой) в raise warning (выполнение запроса продолжается, ошибка запишется в журнал)
        -- https://www.postgrespro.ru/docs/postgresql/current/plpgsql-errors-and-messages
        -- raise;         -- raise the original exception (так работает, но нам нужен warning)
        -- raise warning; -- raise the original exception as warning instead error (так НЕ работает)
        raise warning using
            message = exception_message,
            detail  = concat_ws(E'\n',
                            nullif(exception_detail, ''),
                            'connection_str: ' || connection_str,
                            'CONTEXT: ' || nullif(exception_context, '')
                      ),
            hint    = exception_hint,
            errcode = exception_sqlstate,
            constraint  = exception_constraint,
            schema      = exception_schema,
            table       = exception_table,
            column      = exception_column,
            datatype    = exception_datatype;
end;
$func$;

comment on function public.ping(connection_str text) is 'Get remote IP, latency and clock time difference between current and remote servers';

/*
Пример тестирования для очень плохой сети и нагруженной СУБД:
┌─[ RECORD 1 ]────────────┬───────────────────────────────┐
│ local_connection_start  │ 2026-12-11 10:37:23.938139+00 │
│ remote_addr             │ 192.168.23.186                │
│ remote_connection_start │ 2026-12-11 10:37:27.914872+00 │
│ remote_connection_end   │ 2026-12-11 10:37:44.098835+00 │
│ local_connection_end    │ 2026-12-11 10:37:47.264737+00 │
│ latency                 │ 00:00:07.142635               │
│ time_diff               │ 00:00:00.405416               │
│ local_duration          │ 00:00:23.326598               │
│ remote_duration         │ 00:00:16.183963               │
└─────────────────────────┴───────────────────────────────┘
Time: 23326.982 ms (00:23.327)


Пример тестирования для быстрой сети и СУБД без нагрузки:
select * from public.ping('host=dprs-ent-2 port=5432 dbname=psqlrc_db user=psqlrc_user application_name=cluster_topology_ping');
┌────────────────┬─────────────────┬─────────────────┬─────────────────┬─────────────────┐
│  remote_addr   │     latency     │    time_diff    │ local_duration  │ remote_duration │
├────────────────┼─────────────────┼─────────────────┼─────────────────┼─────────────────┤
│ 192.168.20.152 │ 00:00:00.002498 │ 00:00:01.840996 │ 00:00:00.023617 │ 00:00:00.021119 │
└────────────────┴─────────────────┴─────────────────┴─────────────────┴─────────────────┘
Time: 24.440 ms
*/

-- TEST
do $$
    begin
        --positive
        assert (select latency between '-1s'::interval and '1s'::interval
                   and time_diff between '-1s'::interval and '1s'::interval
                from public.ping('application_name=dblink_ping connect_timeout=3') as t);

        assert (select latency between '-1s'::interval and '1s'::interval
                   and time_diff between '-1s'::interval and '1s'::interval
                from public.ping('application_name=dblink_ping connect_timeout=3 host=localhost') as t);

        --negative
        assert public.ping(null) is null;
    end;
$$;

/*
TODO: Функцию ping() можно (и нужно?) реализовать по другому на PL/pgSQL, причины:
TODO: Заменить "SECURITY DEFINER" на "SECURITY INVOKER", см. функцию dblink_u() и там же описание проблемы в команде "comment on function"
*/
