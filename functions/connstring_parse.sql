drop function if exists public.connstring_parse(text);

create function public.connstring_parse(text)
    returns table(name text, value text, pos int)
    stable
    returns null on null input
    parallel safe
    language sql
    set search_path = 'pg_catalog, pg_temp' -- prevent SQL injection and privilege escalation attacks
begin atomic
    with s as (
        select
            t.m[1] as name,
            regexp_replace(coalesce(t.m[2], t.m[3]), '\\(.)', '\1', 'g') as value,
            t.pos
        from regexp_matches(
            $1,
            -- https://postgrespro.com/docs/enterprise/current/libpq-connect#LIBPQ-CONNSTRING
            $regexp$
                ([^\s=]+)  #1 name
                \s* = \s*  # delimiter
                (?:
                    '
                    ( #2 value inside quotes
                        (?: \\. | [^'\\] )*
                    )
                    '
                    |
                    (?!')
                    ( #3 value without quotes
                        (?: \\. | [^\s\\] )*
                    )
                )
            $regexp$,
            'gx'
        ) with ordinality as t(m, pos)
    )
    -- removes duplicates, leaves last
    select distinct on (name) *
    from s
    order by name, pos desc;
end;

comment on function public.connstring_parse(text) is 'Парсит connection string, возвращает таблицу';

/*
-- TEST
=# select * from public.connstring_parse($$ignore1 dbname='my\_db'connect_timeout=3 connect_timeout=4 application_name=my'app options='a\\=b' ignore2$$);
┌──────────────────┬────────┬─────┐
│       name       │ value  │ pos │
├──────────────────┼────────┼─────┤
│ application_name │ my'app │   4 │
│ connect_timeout  │ 4      │   3 │
│ dbname           │ my_db  │   1 │
│ options          │ a\=b   │   5 │
└──────────────────┴────────┴─────┘
*/