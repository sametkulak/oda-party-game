-- Complete the Quick Quiz bank at exactly 250 unique active questions.
insert into public.quiz_questions (category,question,options,correct_index,explanation,is_active) values
('Dünya Kültürü','Geleneksel Maori halkı hangi ülkenin yerli halkıdır?','["Avustralya","Yeni Zelanda","Fiji","Papua Yeni Gine"]'::jsonb,1,'Maoriler Yeni Zelanda''nın yerli Polinezya halkıdır.',true),
('Bilim','Bir maddenin yoğunluğu nasıl hesaplanır?','["Kütle × hacim","Kütle / hacim","Hacim / kütle","Kütle + hacim"]'::jsonb,1,'Yoğunluk, kütlenin hacme bölünmesiyle hesaplanır.',true)
on conflict (question) do update set category=excluded.category,options=excluded.options,correct_index=excluded.correct_index,explanation=excluded.explanation,is_active=true;

do $$
declare n integer;
begin
 select count(*) into n from public.quiz_questions where is_active=true;
 if n <> 250 then raise exception 'Expected 250 active quiz questions, found %', n; end if;
end $$;
