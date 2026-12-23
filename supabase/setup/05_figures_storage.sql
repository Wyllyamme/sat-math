-- STEP 5 OF 11: run the files in supabase/setup/ in number order, 01 to 11,
-- then 99_check_rules.sql. Works on an empty project and on an existing one;
-- safe to run again. Private storage for question images.
--
-- Question images live in a PRIVATE Storage bucket named "figures".
-- Nobody gets a public link. The site asks for a signed URL that expires
-- after a few minutes, and Storage only signs it if the rules below allow:
--   * the tutor may read, upload, replace and delete every image;
--   * a student may read an image only if a question in one of the quizzes
--     opened for them (table access) uses it, as questions.image or inside
--     questions.choice_images;
--   * signed-out visitors get nothing.
-- An image's key is its path in the bucket, e.g. q/2b7c...e1.png, stored in
-- questions.image or questions.choice_images.

-- 1. The bucket: private, 2 MB max, PNG/JPEG/WebP only (no SVG, which can
--    carry scripts).
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('figures', 'figures', false, 2097152, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do update
  set public             = false,
      file_size_limit    = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- 2. Who may read one image.
create or replace function public.can_read_figure(path text)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_tutor() or exists (
    select 1
      from public.access a
      join public.quizzes z   on z.id = a.quiz_id
      join public.questions q on q.id = any (z.question_ids)
     where a.student_id = auth.uid()
       and (q.image = path or coalesce(q.choice_images, '[]'::jsonb) ? path)
  );
$$;
revoke all on function public.can_read_figure(text) from public, anon;
grant execute on function public.can_read_figure(text) to authenticated;

-- 3. Storage rules for the bucket.
drop policy if exists figures_read   on storage.objects;
drop policy if exists figures_insert on storage.objects;
drop policy if exists figures_update on storage.objects;
drop policy if exists figures_delete on storage.objects;

create policy figures_read on storage.objects for select to authenticated
  using (bucket_id = 'figures' and public.can_read_figure(name));

create policy figures_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'figures' and public.is_tutor());

create policy figures_update on storage.objects for update to authenticated
  using (bucket_id = 'figures' and public.is_tutor())
  with check (bucket_id = 'figures' and public.is_tutor());

create policy figures_delete on storage.objects for delete to authenticated
  using (bucket_id = 'figures' and public.is_tutor());
