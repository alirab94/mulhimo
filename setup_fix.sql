-- إصلاح مُلهِم: يمسح الجداول الفارغة ويعيد إنشاء كل شيء. لا تشغّله بعد بدء الاستخدام.
begin;
drop table if exists public.ai_usage, public.settings, public.results, public.exams, public.notifications,
  public.reports, public.likes, public.messages, public.comments, public.posts, public.files, public.lessons,
  public.admins, public.profiles cascade;
drop function if exists public.is_admin(), public.is_teacher(), public.my_specialty(), public.stamp_author(),
  public.get_exam(uuid), public.submit_exam(uuid,text,int[]), public.use_ai() cascade;
drop policy if exists lib_read on storage.objects;
drop policy if exists lib_new on storage.objects;
drop policy if exists lib_del on storage.objects;

-- مُلهِم: قاعدة البيانات. شغّل الملف كاملاً مرة واحدة في SQL Editor.

create table public.profiles (
  id uuid primary key references auth.users on delete cascade,
  name text not null check (length(name) between 2 and 80),
  directorate text not null check (length(directorate) between 2 and 80),
  school text not null check (length(school) between 2 and 120),
  specialty text not null check (specialty in ('الرياضيات','اللغة العربية','اللغة الإنجليزية','العلوم','الاجتماعيات','التربية الإسلامية','الحاسوب','أخرى')),
  banned boolean not null default false,
  created_at timestamptz not null default now()
);
create table public.admins (id uuid primary key references auth.users on delete cascade);

create function public.is_admin() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from admins where id = auth.uid()) $$;
create function public.is_teacher() returns boolean language sql stable security definer set search_path = public as
$$ select exists(select 1 from profiles where id = auth.uid() and not banned) $$;
create function public.my_specialty() returns text language sql stable security definer set search_path = public as
$$ select specialty from profiles where id = auth.uid() and not banned $$;

create table public.lessons (
  id bigint generated always as identity primary key,
  owner uuid not null default auth.uid() references auth.users on delete cascade,
  title text not null, grade text, goals text, steps text,
  created_at timestamptz not null default now()
);
create table public.files (
  id bigint generated always as identity primary key,
  owner uuid not null default auth.uid() references auth.users on delete cascade,
  title text not null, specialty text not null, path text not null unique,
  created_at timestamptz not null default now()
);
create table public.posts (
  id bigint generated always as identity primary key,
  author uuid not null default auth.uid() references auth.users on delete cascade,
  author_name text, specialty text,
  body text not null check (length(body) between 1 and 2000),
  created_at timestamptz not null default now()
);
create table public.comments (
  id bigint generated always as identity primary key,
  post_id bigint not null references public.posts on delete cascade,
  author uuid not null default auth.uid() references auth.users on delete cascade,
  author_name text, specialty text,
  body text not null check (length(body) between 1 and 1000),
  created_at timestamptz not null default now()
);
create table public.messages (
  id bigint generated always as identity primary key,
  author uuid not null default auth.uid() references auth.users on delete cascade,
  author_name text, specialty text,
  body text not null check (length(body) between 1 and 1000),
  created_at timestamptz not null default now()
);
create table public.likes (
  post_id bigint references public.posts on delete cascade,
  user_id uuid default auth.uid() references auth.users on delete cascade,
  primary key (post_id, user_id)
);
create table public.reports (
  id bigint generated always as identity primary key,
  post_id bigint not null references public.posts on delete cascade,
  reporter uuid not null default auth.uid() references auth.users on delete cascade,
  created_at timestamptz not null default now(),
  unique (post_id, reporter)
);

-- الاسم والتخصص يُؤخذان من الحساب نفسه، فلا يمكن انتحالهما
create function public.stamp_author() returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.author := auth.uid();
  select name, specialty into new.author_name, new.specialty from profiles where id = auth.uid();
  new.created_at := now();
  return new;
end $$;
create trigger stamp before insert on public.posts for each row execute function public.stamp_author();
create trigger stamp before insert on public.comments for each row execute function public.stamp_author();
create trigger stamp before insert on public.messages for each row execute function public.stamp_author();

create table public.notifications (
  id bigint generated always as identity primary key,
  title text not null, body text, specialty text, -- فارغ = للكل
  created_at timestamptz not null default now()
);
create table public.exams (
  id uuid primary key default gen_random_uuid(),
  owner uuid not null default auth.uid() references auth.users on delete cascade,
  title text not null,
  questions jsonb not null, -- [{"q":"..","options":[".."],"answer":0}]
  created_at timestamptz not null default now()
);
create table public.results (
  id bigint generated always as identity primary key,
  exam_id uuid not null references public.exams on delete cascade,
  student text not null, score int not null, total int not null,
  created_at timestamptz not null default now()
);
create table public.settings (id int primary key default 1 check (id = 1), daily_ai_limit int not null default 10);
insert into public.settings default values;
create table public.ai_usage (user_id uuid, day date, used int not null default 0, primary key (user_id, day));

-- الصلاحيات
alter table public.profiles enable row level security;
alter table public.admins enable row level security;
alter table public.lessons enable row level security;
alter table public.files enable row level security;
alter table public.posts enable row level security;
alter table public.comments enable row level security;
alter table public.messages enable row level security;
alter table public.likes enable row level security;
alter table public.reports enable row level security;
alter table public.notifications enable row level security;
alter table public.exams enable row level security;
alter table public.results enable row level security;
alter table public.settings enable row level security;
alter table public.ai_usage enable row level security;

create policy p_read on public.profiles for select using (id = auth.uid() or is_admin());
create policy p_new on public.profiles for insert with check (id = auth.uid() and not banned);
create policy p_admin_upd on public.profiles for update using (is_admin());
create policy p_admin_del on public.profiles for delete using (is_admin());
create policy a_read on public.admins for select using (id = auth.uid());

create policy l_own on public.lessons for all using (owner = auth.uid() and is_teacher()) with check (owner = auth.uid() and is_teacher());

create policy f_read on public.files for select using (is_teacher() or is_admin());
create policy f_new on public.files for insert with check ((is_teacher() and owner = auth.uid()) or is_admin());
create policy f_del on public.files for delete using (is_admin());

create policy po_read on public.posts for select using (specialty = my_specialty() or is_admin());
create policy po_new on public.posts for insert with check (specialty = my_specialty());
create policy po_del on public.posts for delete using ((author = auth.uid() and is_teacher()) or is_admin());

create policy c_read on public.comments for select using (is_admin() or exists(select 1 from posts p where p.id = post_id and p.specialty = my_specialty()));
create policy c_new on public.comments for insert with check (exists(select 1 from posts p where p.id = post_id and p.specialty = my_specialty()));
create policy c_del on public.comments for delete using ((author = auth.uid() and is_teacher()) or is_admin());

create policy m_read on public.messages for select using (specialty = my_specialty() or is_admin());
create policy m_new on public.messages for insert with check (specialty = my_specialty());
create policy m_del on public.messages for delete using (is_admin());

create policy li_read on public.likes for select using (exists(select 1 from posts p where p.id = post_id and p.specialty = my_specialty()));
create policy li_new on public.likes for insert with check (user_id = auth.uid() and exists(select 1 from posts p where p.id = post_id and p.specialty = my_specialty()));
create policy li_del on public.likes for delete using (user_id = auth.uid());

create policy r_new on public.reports for insert with check (reporter = auth.uid() and exists(select 1 from posts p where p.id = post_id and p.specialty = my_specialty()));
create policy r_read on public.reports for select using (is_admin());
create policy r_del on public.reports for delete using (is_admin());

create policy n_read on public.notifications for select using (is_admin() or (is_teacher() and (specialty is null or specialty = my_specialty())));
create policy n_admin on public.notifications for all using (is_admin()) with check (is_admin());

create policy e_own on public.exams for all using (owner = auth.uid() and is_teacher()) with check (owner = auth.uid() and is_teacher());
create policy e_count on public.exams for select using (is_admin());
create policy res_read on public.results for select using (exists(select 1 from exams e where e.id = exam_id and e.owner = auth.uid()));

create policy s_read on public.settings for select using (true);
create policy s_admin on public.settings for update using (is_admin());
create policy u_admin on public.ai_usage for select using (is_admin());

-- الطالب: يرى الأسئلة بدون الإجابات، والتصحيح على الخادم
create function public.get_exam(eid uuid) returns jsonb language sql stable security definer set search_path = public as
$$ select jsonb_build_object('title', e.title, 'questions',
     (select jsonb_agg(q - 'answer' order by i) from jsonb_array_elements(e.questions) with ordinality as t(q, i)))
   from exams e where e.id = eid $$;

create function public.submit_exam(eid uuid, student text, answers int[]) returns jsonb language plpgsql security definer set search_path = public as $$
declare qs jsonb; total int; score int := 0;
begin
  select questions into qs from exams where id = eid;
  if qs is null or length(trim(student)) < 2 or length(student) > 80 then raise exception 'invalid'; end if;
  total := jsonb_array_length(qs);
  for i in 0..total - 1 loop
    if (qs->i->>'answer')::int = answers[i + 1] then score := score + 1; end if;
  end loop;
  insert into results(exam_id, student, score, total) values (eid, trim(student), score, total);
  return jsonb_build_object('score', score, 'total', total);
end $$;

create function public.use_ai() returns boolean language plpgsql security definer set search_path = public as $$
declare n int; lim int;
begin
  if not is_teacher() then return false; end if;
  select daily_ai_limit into lim from settings;
  insert into ai_usage values (auth.uid(), current_date, 1)
    on conflict (user_id, day) do update set used = ai_usage.used + 1
    returning used into n;
  return n <= lim;
end $$;

-- ملفات المكتبة
insert into storage.buckets (id, name, public, file_size_limit) values ('library', 'library', false, 10485760) on conflict (id) do nothing;
create policy lib_read on storage.objects for select using (bucket_id = 'library' and (public.is_teacher() or public.is_admin()));
create policy lib_new on storage.objects for insert with check (bucket_id = 'library' and (public.is_teacher() or public.is_admin()) and (storage.foldername(name))[1] = auth.uid()::text);
create policy lib_del on storage.objects for delete using (bucket_id = 'library' and public.is_admin());

-- الدردشة الفورية
alter publication supabase_realtime add table public.messages;

-- صلاحيات الوصول
grant usage on schema public to anon, authenticated, service_role;
grant select, insert, update, delete on all tables in schema public to authenticated, service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
grant execute on all functions in schema public to anon, authenticated, service_role;
insert into public.admins values ('8d18aba6-acce-487b-900e-c5ae423f68e4');
commit;

select (select count(*) from pg_policies where schemaname='public') as policies,
  (select count(*) from storage.buckets where id='library') as bucket,
  (select count(*) from public.admins) as admins;
