drop function if exists public.email_parse(
    email text,
    username out text,
    domain out text
);

create function public.email_parse(
    email text,
    username out text,
    domain out text
)
    returns record
    immutable
    returns null on null input
    parallel safe
    language sql
    set search_path = 'pg_catalog, pg_temp' -- prevent SQL injection and privilege escalation attacks
    cost 5
begin atomic
    -- https://en.wikipedia.org/wiki/Email_address
    select t[1] as username, t[2] as domain
    from regexp_match(email, '^(.+)@([^@\s]+)$', '') as t
    where octet_length(email) between 6 and 320
      and position('@' in email) > 1 --speed improves
      and octet_length(t[1]) <= 64 and octet_length(t[2]) <= 255;
end;

comment on function public.email_parse(
    email text,
    username out text,
    domain out text
) is $$
    Парсит email, возвращает record из 2-х элементов: username и domain.
    Возвращает null, если email невалиден (минимальная проверка синтаксиса).
$$;

-- TEST
do $$
    begin
        --positive
        assert (select username = '111@222' and domain = 'ya.ru'
                from public.email_parse('111@222@ya.ru') as t);
        --negative
        assert public.email_parse('123@') is null;
        assert public.email_parse('@123') is null;
        assert public.email_parse('do@it. com') is null;
    end;
$$;
