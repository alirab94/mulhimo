-- المولد الذكي: فهرس الكتب (الوحدات والدروس). آمن: لا يمسح أي بيانات، ويمكن تشغيله أكثر من مرة
begin;
create table if not exists public.book_index (
  subject_id bigint not null references public.subjects on delete cascade,
  semester int not null check (semester in (1,2)),
  units jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (subject_id, semester)
);
alter table public.book_index enable row level security;
drop policy if exists bi_read on public.book_index;
create policy bi_read on public.book_index for select using (public.is_admin()
  or exists(select 1 from public.subjects s where s.id = subject_id and s.specialty = public.my_specialty()));
drop policy if exists bi_admin on public.book_index;
create policy bi_admin on public.book_index for all using (public.is_admin()) with check (public.is_admin());
grant select, insert, update, delete on public.book_index to authenticated;
grant all on public.book_index to service_role;
commit;
select 'تم تحديث قاعدة البيانات' as status;
