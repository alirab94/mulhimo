-- قائمة المواد الجديدة وملفات المعلمين. آمن: لا يمسح أي بيانات، ويمكن تشغيله أكثر من مرة
begin;
alter table public.profiles drop constraint if exists profiles_specialty_check;
do $$
declare t text;
begin
  for t in select c.table_name from information_schema.columns c join information_schema.tables x using (table_schema, table_name)
           where c.table_schema = 'public' and c.column_name = 'specialty' and x.table_type = 'BASE TABLE' loop
    execute format('update public.%I set specialty = case specialty when %L then %L else %L end where specialty in (%L, %L)',
      t, 'الاجتماعيات', 'الدراسات الاجتماعية', 'المهارات الرقمية', 'الاجتماعيات', 'الحاسوب');
  end loop;
end $$;
update public.exams set subject = case subject when 'الاجتماعيات' then 'الدراسات الاجتماعية' else 'المهارات الرقمية' end where subject in ('الاجتماعيات','الحاسوب');
alter table public.profiles add constraint profiles_specialty_check check (specialty in
  ('اللغة العربية','اللغة الإنجليزية','التربية الإسلامية','العلوم','الدراسات الاجتماعية','الرياضيات','المهارات الرقمية','التربية الفنية','الثقافة المالية','التربية الرياضية','التربية المهنية','أخرى'));
-- ملفات المعلمين بالمواد الدراسية: روابط Drive فقط، مع سبب للإبلاغ
alter table public.items drop constraint if exists items_kind_check;
alter table public.items add constraint items_kind_check check (kind in ('book','guide','worksheet','material','plan','analysis','prep','other'));
update public.items set kind = 'prep' where kind = 'plan' and plan is not null;
drop policy if exists i_new on public.items;
create policy i_new on public.items for insert with check (public.is_admin() or (owner = auth.uid()
  and kind in ('worksheet','material','plan','analysis','prep','other')
  and path is null and (plan is not null or url ~ '^https://(drive|docs)\.google\.com/')
  and exists(select 1 from public.subjects s where s.id = subject_id and s.specialty = public.my_specialty())));
alter table public.reports add column if not exists reason text check (length(reason) <= 500);
-- الإشعارات: لكل معلم إشعاراته
create table if not exists public.alerts (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users on delete cascade,
  title text not null, body text check (length(body) <= 2000),
  post_id bigint references public.posts on delete cascade,
  comment_id bigint references public.comments on delete cascade,
  link text, read boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists alerts_user on public.alerts (user_id, created_at desc);
alter table public.alerts enable row level security;
drop policy if exists al_read on public.alerts;
create policy al_read on public.alerts for select using (user_id = auth.uid() and public.is_teacher());
drop policy if exists al_upd on public.alerts;
create policy al_upd on public.alerts for update using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists al_del on public.alerts;
create policy al_del on public.alerts for delete using (user_id = auth.uid());
drop policy if exists al_admin on public.alerts;
create policy al_admin on public.alerts for insert with check (public.is_admin());
grant select, insert, update, delete on public.alerts to authenticated, service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;

-- تعليق على منشوري أو رد على تعليقي
create or replace function public.alert_comment() returns trigger language plpgsql security definer set search_path = public as $$
declare owner_id uuid; parent_author uuid; l text := 'community/' || new.post_id || '/' || new.id;
begin
  select author into owner_id from posts where id = new.post_id;
  select author into parent_author from comments where id = new.parent_id;
  if parent_author is not null and parent_author <> new.author then
    insert into alerts(user_id, title, body, post_id, comment_id, link) values (parent_author, new.author_name || ' ردّ على تعليقك', left(new.body, 200), new.post_id, new.id, l);
  end if;
  if owner_id <> new.author and owner_id is distinct from parent_author then
    insert into alerts(user_id, title, body, post_id, comment_id, link) values (owner_id, new.author_name || ' علّق على منشورك', left(new.body, 200), new.post_id, new.id, l);
  end if;
  return new;
end $$;
drop trigger if exists alert_comment on public.comments;
create trigger alert_comment after insert on public.comments for each row execute function public.alert_comment();

-- رد المشرف على اقتراح أو رسالة
create or replace function public.alert_feedback() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into alerts(user_id, title, body, link) values (new.user_id, 'المشرف ردّ على رسالتك (' || new.type || ')', left(new.reply, 200), 'feedback');
  return new;
end $$;
drop trigger if exists alert_feedback on public.feedback;
create trigger alert_feedback after update of reply on public.feedback for each row
  when (new.reply is not null and new.reply is distinct from old.reply) execute function public.alert_feedback();

-- إشعار المشرف العام يصل لكل معلم مقصود
create or replace function public.alert_broadcast() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into alerts(user_id, title, body) select id, new.title, new.body from profiles where new.specialty is null or specialty = new.specialty;
  return new;
end $$;
drop trigger if exists alert_broadcast on public.notifications;
create trigger alert_broadcast after insert on public.notifications for each row execute function public.alert_broadcast();

-- المعلم الجديد يرى آخر الإشعارات العامة
create or replace function public.alert_welcome() returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into alerts(user_id, title, body, created_at) select new.id, title, body, created_at from notifications
    where specialty is null or specialty = new.specialty order by created_at desc limit 10;
  return new;
end $$;
drop trigger if exists alert_welcome on public.profiles;
create trigger alert_welcome after insert on public.profiles for each row execute function public.alert_welcome();

-- الإشعارات العامة السابقة، مرة واحدة فقط
insert into public.alerts(user_id, title, body, created_at)
  select p.id, n.title, n.body, n.created_at from public.profiles p join public.notifications n on n.specialty is null or n.specialty = p.specialty
  where not exists (select 1 from public.alerts);
commit;
select 'تم تحديث قاعدة البيانات' as status;
