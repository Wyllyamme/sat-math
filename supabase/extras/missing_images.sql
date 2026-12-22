-- READ-ONLY. Questions whose image is not in the private bucket "figures".
-- Must return no rows once the images are uploaded (docs/PRODUCTION-SETUP.md step 6).
-- Shows question ids and image keys only: no question content.
select q.id as question_id, 'image' as used_as, q.image as image_key
  from public.questions q
 where q.image is not null
   and not exists (select 1 from storage.objects o where o.bucket_id = 'figures' and o.name = q.image)
union all
select q.id, 'choice image', p.path
  from public.questions q
 cross join lateral jsonb_array_elements_text(
   case when jsonb_typeof(q.choice_images) = 'array' then q.choice_images else '[]'::jsonb end) p(path)
 where not exists (select 1 from storage.objects o where o.bucket_id = 'figures' and o.name = p.path)
order by 1;
