-- كل تحديثات مُلهِم من التعديل الثالث إلى التاسع. آمن: لا يمسح أي بيانات
begin;
-- تحضير الدروس. آمن: لا يمسح أي بيانات، ويمكن تشغيله أكثر من مرة
alter table public.lessons add column if not exists data jsonb;
alter table public.items add column if not exists plan jsonb;
-- الامتحانات. آمن: لا يمسح أي بيانات، ويمكن تشغيله أكثر من مرة
alter table public.exams add column if not exists specialty text, add column if not exists grade int check (grade between 1 and 12),
  add column if not exists semester int check (semester in (1,2)), add column if not exists subject text, add column if not exists author_name text,
  add column if not exists url text check (url is null or url like 'https://%'), add column if not exists path text;
alter table public.exams alter column questions drop not null;
alter table public.results add column if not exists teacher uuid;
update public.exams e set specialty = p.specialty, author_name = p.name from public.profiles p where p.id = e.owner and e.specialty is null;
update public.results r set teacher = e.owner from public.exams e where e.id = r.exam_id and r.teacher is null;

drop trigger if exists stamp on public.exams;
create trigger stamp before insert on public.exams for each row execute function public.stamp_owner();

-- الامتحان يراه معلمو نفس التخصص، والنتائج يراها صاحب الرابط فقط
drop policy if exists e_own on public.exams;
drop policy if exists e_count on public.exams;
drop policy if exists e_read on public.exams;
create policy e_read on public.exams for select using (public.is_admin() or (public.is_teacher() and (owner = auth.uid() or specialty = public.my_specialty())));
drop policy if exists e_new on public.exams;
create policy e_new on public.exams for insert with check (public.is_admin() or (owner = auth.uid() and specialty = public.my_specialty()));
drop policy if exists e_del on public.exams;
create policy e_del on public.exams for delete using (public.is_admin() or (owner = auth.uid() and public.is_teacher()));
drop policy if exists res_read on public.results;
create policy res_read on public.results for select using (teacher = auth.uid() and (public.is_teacher() or public.is_admin()));

create or replace function public.get_exam(eid uuid) returns jsonb language sql stable security definer set search_path = public as
$$ select jsonb_build_object('title', e.title, 'questions',
     (select jsonb_agg(q - 'answer' order by i) from jsonb_array_elements(e.questions) with ordinality as t(q, i)))
   from exams e where e.id = eid and e.questions is not null $$;

drop function if exists public.submit_exam(uuid,text,int[]);
create or replace function public.submit_exam(eid uuid, tid uuid, student text, answers int[]) returns jsonb language plpgsql security definer set search_path = public as $$
declare ex exams; total int; score int := 0;
begin
  select * into ex from exams where id = eid;
  if ex.questions is null or length(trim(student)) < 2 or length(student) > 80 then raise exception 'invalid'; end if;
  tid := coalesce(tid, ex.owner);
  if not (tid = ex.owner or exists(select 1 from admins where id = tid)
          or exists(select 1 from profiles where id = tid and specialty = ex.specialty and not banned)) then raise exception 'invalid'; end if;
  total := jsonb_array_length(ex.questions);
  for i in 0..total - 1 loop
    if (ex.questions->i->>'answer')::int = answers[i + 1] then score := score + 1; end if;
  end loop;
  insert into results(exam_id, teacher, student, score, total) values (eid, tid, trim(student), score, total);
  return jsonb_build_object('score', score, 'total', total);
end $$;
grant execute on function public.get_exam(uuid), public.submit_exam(uuid,uuid,text,int[]) to anon, authenticated;
-- ملتقى المعلمين. آمن: لا يمسح أي بيانات، ويمكن تشغيله أكثر من مرة
alter table public.posts add column if not exists path text;
alter table public.comments add column if not exists path text,
  add column if not exists parent_id bigint references public.comments on delete cascade;
-- يسمح بمنشور أو تعليق فيه ملف فقط
alter table public.posts drop constraint if exists posts_body_check;
alter table public.posts add constraint posts_body_check check (length(body) <= 2000 and (length(body) > 0 or path is not null));
alter table public.comments drop constraint if exists comments_body_check;
alter table public.comments add constraint comments_body_check check (length(body) <= 1000 and (length(body) > 0 or path is not null));

-- الرد يكون على تعليق من نفس المنشور فقط
create or replace function public.reply_ok(pid bigint, post bigint) returns boolean language sql stable security definer set search_path = public as
$$ select pid is null or exists(select 1 from comments c where c.id = pid and c.post_id = post and c.parent_id is null) $$;
drop policy if exists c_new on public.comments;
create policy c_new on public.comments for insert with check (public.reply_ok(parent_id, post_id)
  and exists(select 1 from public.posts p where p.id = post_id and p.specialty = public.my_specialty()));

create table if not exists public.comment_likes (
  comment_id bigint references public.comments on delete cascade,
  user_id uuid default auth.uid() references auth.users on delete cascade,
  primary key (comment_id, user_id)
);
alter table public.comment_likes enable row level security;
drop policy if exists cl_read on public.comment_likes;
create policy cl_read on public.comment_likes for select using (exists(select 1 from public.comments c join public.posts p on p.id = c.post_id where c.id = comment_id and p.specialty = public.my_specialty()));
drop policy if exists cl_new on public.comment_likes;
create policy cl_new on public.comment_likes for insert with check (user_id = auth.uid() and exists(select 1 from public.comments c join public.posts p on p.id = c.post_id where c.id = comment_id and p.specialty = public.my_specialty()));
drop policy if exists cl_del on public.comment_likes;
create policy cl_del on public.comment_likes for delete using (user_id = auth.uid());

alter table public.reports add column if not exists comment_id bigint references public.comments on delete cascade;
drop policy if exists r_comment on public.reports;
create policy r_comment on public.reports for insert with check (reporter = auth.uid() and exists(select 1 from public.comments c join public.posts p on p.id = c.post_id where c.id = comment_id and p.specialty = public.my_specialty()));

grant select, insert, update, delete on public.comment_likes to authenticated, service_role;
-- حسابي + اقتراحات وتواصل. آمن: لا يمسح أي بيانات، ويمكن تشغيله أكثر من مرة
-- المعلم يعدل اسمه ومديريته ومدرسته فقط (التخصص للمشرف)
create or replace function public.update_profile(p_name text, p_directorate text, p_school text) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_teacher() then raise exception 'not allowed'; end if;
  update profiles set name = trim(p_name), directorate = trim(p_directorate), school = trim(p_school) where id = auth.uid();
end $$;
-- تغيير الاسم يظهر على المنشورات والملفات القديمة
create or replace function public.sync_name() returns trigger language plpgsql security definer set search_path = public as $$
begin
  update posts set author_name = new.name where author = new.id;
  update comments set author_name = new.name where author = new.id;
  update items set author_name = new.name where owner = new.id;
  update exams set author_name = new.name where owner = new.id;
  return new;
end $$;
drop trigger if exists sync_name on public.profiles;
create trigger sync_name after update of name on public.profiles for each row when (old.name is distinct from new.name) execute function public.sync_name();

create table if not exists public.feedback (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  author_name text, school text, specialty text,
  type text not null check (type in ('اقتراح','مشكلة','استفسار')),
  body text not null check (length(body) between 1 and 2000),
  path text, reply text, seen boolean not null default false, reply_seen boolean not null default true,
  created_at timestamptz not null default now()
);
create or replace function public.stamp_feedback() returns trigger language plpgsql security definer set search_path = public as $$
begin
  new.user_id := auth.uid(); new.reply := null; new.seen := false; new.reply_seen := true; new.created_at := now();
  select name, school, specialty into new.author_name, new.school, new.specialty from profiles where id = auth.uid();
  return new;
end $$;
drop trigger if exists stamp on public.feedback;
create trigger stamp before insert on public.feedback for each row execute function public.stamp_feedback();
alter table public.feedback enable row level security;
drop policy if exists fb_read on public.feedback;
create policy fb_read on public.feedback for select using (public.is_admin() or (user_id = auth.uid() and public.is_teacher()));
drop policy if exists fb_new on public.feedback;
create policy fb_new on public.feedback for insert with check (user_id = auth.uid() and public.is_teacher());
drop policy if exists fb_upd on public.feedback;
create policy fb_upd on public.feedback for update using (public.is_admin());
drop policy if exists fb_del on public.feedback;
create policy fb_del on public.feedback for delete using (public.is_admin());
create or replace function public.seen_replies() returns void language sql security definer set search_path = public as
$$ update feedback set reply_seen = true where user_id = auth.uid() $$;
grant select, insert, update, delete on public.feedback to authenticated, service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;

-- صور الرسائل لا يراها إلا صاحبها والمشرف
drop policy if exists lib_read on storage.objects;
create policy lib_read on storage.objects for select using (bucket_id = 'library' and (public.is_admin() or (public.is_teacher()
  and ((storage.foldername(name))[2] is distinct from 'fb' or (storage.foldername(name))[1] = auth.uid()::text))));
commit;
select 'تم تحديث قاعدة البيانات' as status;
