-- Add eight additional Turkish general-knowledge questions to complete the 500-question active pool.
insert into public.quiz_questions (category, question, options, correct_index, explanation, is_active)
values
('Türkiye','Göbeklitepe arkeolojik alanı hangi ilimizdedir?','["Gaziantep","Şanlıurfa","Mardin","Diyarbakır"]'::jsonb,1,'Göbeklitepe, Şanlıurfa kent merkezinin kuzeydoğusunda yer alır.',true),
('Türkiye','Çatalhöyük Neolitik kenti hangi ilimizin sınırları içindedir?','["Konya","Aksaray","Niğde","Karaman"]'::jsonb,0,'Çatalhöyük, Konya''nın Çumra ilçesi yakınındadır.',true),
('Türkiye','Türkiye''nin ilk millî parkı hangisidir?','["Uludağ Millî Parkı","Yozgat Çamlığı Millî Parkı","Soğuksu Millî Parkı","Kuş Cenneti Millî Parkı"]'::jsonb,1,'Yozgat Çamlığı, 1958 yılında Türkiye''nin ilk millî parkı ilan edilmiştir.',true),
('Tarih','Türk Dil Kurumu hangi yıl kurulmuştur?','["1923","1928","1932","1938"]'::jsonb,2,'Türk Dili Tetkik Cemiyeti adıyla 12 Temmuz 1932''de kurulmuştur.',true),
('Edebiyat & Sanat','Mimar Sinan''ın “kalfalık eserim” dediği yapı hangisidir?','["Selimiye Camii","Süleymaniye Camii","Şehzade Camii","Rüstem Paşa Camii"]'::jsonb,1,'Mimar Sinan Süleymaniye Camii''ni kalfalık, Selimiye Camii''ni ustalık eseri olarak tanımlar.',true),
('Edebiyat & Sanat','Geleneksel ebru sanatında desenler hangi yüzey üzerinde oluşturulur?','["Kumaş","Su yüzeyi","Cam","Ahşap"]'::jsonb,1,'Ebru sanatında boyalar su yüzeyinde şekillendirilir ve kâğıda aktarılır.',true),
('Türkiye','Pamukkale travertenleri hangi ilimizde bulunur?','["Muğla","Denizli","Aydın","Afyonkarahisar"]'::jsonb,1,'Pamukkale, Denizli ilinin sınırları içindedir.',true),
('Türkiye','Antik Troya kenti hangi ilimizin sınırları içindedir?','["Balıkesir","İzmir","Çanakkale","Tekirdağ"]'::jsonb,2,'Troya arkeolojik alanı Çanakkale''nin Tevfikiye köyü yakınındadır.',true)
on conflict (question) do nothing;

do $$
declare n integer;
begin
  select count(*) into n from public.quiz_questions where is_active = true;
  if n <> 500 then
    raise exception 'Expected exactly 500 active quiz questions, found %', n;
  end if;
  if exists (
    select 1 from public.quiz_questions
    where is_active = true
      and (jsonb_typeof(options) <> 'array' or jsonb_array_length(options) <> 4
           or correct_index < 0 or correct_index > 3)
  ) then
    raise exception 'Quiz question validation failed: each active question must have four options and a valid correct_index';
  end if;
end $$;
