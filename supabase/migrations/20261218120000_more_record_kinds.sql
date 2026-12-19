-- Adds the record kinds used for handwriting practice, conversations and tutor memories.
alter table public.learner_records drop constraint learner_records_kind_check;
alter table public.learner_records add constraint learner_records_kind_check
  check (kind in ('vocabulary','study_day','attempt','homework','practice','conversation','memory','course','milestone','setting'));
