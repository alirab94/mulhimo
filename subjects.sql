-- المواد الدراسية. آمن: لا يمسح أي بيانات، ويمكن تشغيله أكثر من مرة
begin;
create table if not exists public.subjects (
  id bigint generated always as identity primary key,
  name text not null check (length(name) between 1 and 80),
  grade int not null check (grade between 1 and 12),
  specialty text not null,
  unique (name, grade, specialty)
);
create table if not exists public.items (
  id bigint generated always as identity primary key,
  owner uuid not null default auth.uid() references auth.users on delete cascade,
  author_name text,
  subject_id bigint not null references public.subjects on delete cascade,
  semester int not null check (semester in (1,2)),
  kind text not null check (kind in ('book','guide','worksheet','plan')),
  title text not null check (length(title) between 1 and 150),
  url text check (url is null or url like 'https://%'),
  path text,
  created_at timestamptz not null default now()
);
create or replace function public.stamp_owner() returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.owner := auth.uid();
  new.author_name := coalesce((select name from profiles where id = auth.uid()), 'المشرف');
  return new;
end $$;
drop trigger if exists stamp on public.items;
create trigger stamp before insert on public.items for each row execute function public.stamp_owner();

alter table public.subjects enable row level security;
alter table public.items enable row level security;
drop policy if exists su_read on public.subjects;
create policy su_read on public.subjects for select using (public.is_admin() or specialty = public.my_specialty());
drop policy if exists su_admin on public.subjects;
create policy su_admin on public.subjects for all using (public.is_admin()) with check (public.is_admin());
drop policy if exists i_read on public.items;
create policy i_read on public.items for select using (public.is_admin() or exists(select 1 from public.subjects s where s.id = subject_id and s.specialty = public.my_specialty()));
drop policy if exists i_new on public.items;
create policy i_new on public.items for insert with check (public.is_admin() or (owner = auth.uid() and kind in ('worksheet','plan') and exists(select 1 from public.subjects s where s.id = subject_id and s.specialty = public.my_specialty())));
drop policy if exists i_del on public.items;
create policy i_del on public.items for delete using (public.is_admin() or (owner = auth.uid() and public.is_teacher()));

-- الإبلاغ عن ملف
alter table public.reports alter column post_id drop not null;
alter table public.reports add column if not exists item_id bigint references public.items on delete cascade;
drop policy if exists r_item on public.reports;
create policy r_item on public.reports for insert with check (reporter = auth.uid() and public.is_teacher() and exists(select 1 from public.items i where i.id = item_id));

-- المعلم يحذف ملفاته المرفوعة
drop policy if exists lib_del_own on storage.objects;
create policy lib_del_own on storage.objects for delete using (bucket_id = 'library' and public.is_teacher() and (storage.foldername(name))[1] = auth.uid()::text);

grant select, insert, update, delete on public.subjects, public.items to authenticated, service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
commit;
select 'تمت إضافة المواد الدراسية' as status;
