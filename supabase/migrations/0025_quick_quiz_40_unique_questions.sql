-- 40 additional unique general-knowledge questions.
insert into public.quiz_questions (category,question,options,correct_index,explanation,is_active)
values
('Türkiye','İshak Paşa Sarayı hangi ilimizdedir?','["Kars","Ağrı","Van","Erzurum"]'::jsonb,1,'İshak Paşa Sarayı Ağrı''nın Doğubayazıt ilçesindedir.',true),
('Türkiye','Aizanoi Antik Kenti hangi ilimizdedir?','["Uşak","Kütahya","Afyonkarahisar","Eskişehir"]'::jsonb,1,'Aizanoi Antik Kenti Kütahya''dadır.',true),
('Türkiye','Aspendos Antik Tiyatrosu hangi ilimizdedir?','["Muğla","Antalya","Mersin","İzmir"]'::jsonb,1,'Aspendos Antik Tiyatrosu Antalya''nın Serik ilçesindedir.',true),
('Türkiye','Türkiye''nin en güney ucu hangi burundur?','["İnceburun","Anamur Burnu","Avlaka Burnu","Baba Burnu"]'::jsonb,1,'Anamur Burnu Türkiye''nin en güney noktasıdır.',true),
('Türkiye','Türkiye''nin en batı ucu hangi burundur?','["İnceburun","Anamur Burnu","Avlaka Burnu","Baba Burnu"]'::jsonb,2,'Avlaka Burnu Gökçeada''da Türkiye''nin en batı ucudur.',true),
('Tarih','Antik Mısır''da hükümdarlara verilen unvan hangisidir?','["Sezar","Firavun","Khan","Şogun"]'::jsonb,1,'Antik Mısır hükümdarları firavun unvanını kullanırdı.',true),
('Tarih','Amerikan Bağımsızlık Bildirgesi hangi yıl kabul edildi?','["1776","1789","1812","1865"]'::jsonb,0,'Amerikan Bağımsızlık Bildirgesi 1776''da kabul edildi.',true),
('Tarih','İlk insanlı uzay uçuşunu yapan kozmonot kimdir?','["Neil Armstrong","Yuri Gagarin","John Glenn","Valentina Tereşkova"]'::jsonb,1,'Yuri Gagarin 1961''de uzaya çıkan ilk insan oldu.',true),
('Tarih','Roma İmparatorluğu''nun doğu başkenti olarak gelişen şehir hangisidir?','["Atina","Konstantinopolis","Kartaca","Pompeii"]'::jsonb,1,'Konstantinopolis Doğu Roma''nın başkentiydi.',true),
('Tarih','Antik Yunan''da demokrasiyle özdeşleşen şehir devleti hangisidir?','["Sparta","Atina","Korint","Thebai"]'::jsonb,1,'Atina antik demokrasinin gelişimiyle tanınır.',true),
('Coğrafya','Dünyanın en yüksek şelalesi hangisidir?','["Niagara","Angel Şelalesi","Victoria","Iguazu"]'::jsonb,1,'Angel Şelalesi Venezuela''dadır.',true),
('Coğrafya','Madagaskar hangi okyanusta bulunur?','["Atlas","Pasifik","Hint","Arktik"]'::jsonb,2,'Madagaskar Hint Okyanusu''ndadır.',true),
('Coğrafya','Mısır ile Suudi Arabistan arasında bulunan deniz hangisidir?','["Karadeniz","Kızıldeniz","Baltık Denizi","Adriyatik"]'::jsonb,1,'Kızıldeniz Mısır ile Arap Yarımadası arasında uzanır.',true),
('Coğrafya','Dünyanın en uzun kıta sıradağları hangisidir?','["Alpler","And Dağları","Himalayalar","Ural Dağları"]'::jsonb,1,'And Dağları Güney Amerika''nın batısı boyunca uzanır.',true),
('Coğrafya','Yeni Zelanda''nın başkenti hangisidir?','["Auckland","Christchurch","Wellington","Hamilton"]'::jsonb,2,'Yeni Zelanda''nın başkenti Wellington''dur.',true),
('Bilim','İnsan kalbinde kaç odacık bulunur?','["2","3","4","5"]'::jsonb,2,'İnsan kalbi dört odacıklıdır.',true),
('Bilim','İnsan vücudunda en fazla bulunan mineral hangisidir?','["Demir","Kalsiyum","Sodyum","Potasyum"]'::jsonb,1,'Kalsiyum vücutta en bol bulunan mineraldir.',true),
('Bilim','Bir sıvının gaz hâline geçmesine genel olarak ne denir?','["Yoğuşma","Buharlaşma","Donma","Süblimleşme"]'::jsonb,1,'Buharlaşma sıvının gaz hâline geçmesidir.',true),
('Bilim','Gökkuşağının oluşmasında su damlalarında hangi optik olaylar etkilidir?','["Yalnız soğurulma","Kırılma ve yansıma","Yalnız iletim","Manyetik alan"]'::jsonb,1,'Su damlalarında ışık kırılır, yansır ve renklere ayrılır.',true),
('Bilim','Işığın boşluktaki hızı yaklaşık kaç km/s''dir?','["30.000","150.000","300.000","3.000.000"]'::jsonb,2,'Işık boşlukta saniyede yaklaşık 300.000 kilometre yol alır.',true),
('Doğa','Koalalar doğal olarak hangi ülkede yaşar?','["Avustralya","Kanada","Brezilya","Hindistan"]'::jsonb,0,'Koalalar Avustralya''ya özgü keselilerdir.',true),
('Doğa','Balinalar solunum yapabilmek için neden yüzeye çıkar?','["Solungaç kullandıkları için","Akciğerle nefes aldıkları için","Derileriyle nefes aldıkları için","Suda oksijen ürettikleri için"]'::jsonb,1,'Balinalar memelidir ve akciğerleriyle hava solurlar.',true),
('Doğa','Kaktüsler hangi iklim koşullarına uyumludur?','["Soğuk ve nemli","Kurak ve sıcak","Kutup","Yağışlı tropik"]'::jsonb,1,'Kaktüsler su depolayarak kurak ortamlara uyum sağlar.',true),
('Doğa','Bir bal arısı bal üretiminde çiçeklerden öncelikle ne toplar?','["Nektar","Toprak","Kum","Yaprak"]'::jsonb,0,'Arılar nektarı bal üretiminde kullanır.',true),
('Teknoloji','USB kısaltmasının açılımı nedir?','["Universal Serial Bus","United System Board","User Signal Base","Unified Storage Block"]'::jsonb,0,'USB, Universal Serial Bus anlamına gelir.',true),
('Teknoloji','Wi-Fi hangi tür iletişimi sağlar?','["Kablosuz yerel ağ","Uydu yayını","Kablolu internet","Analog telefon"]'::jsonb,0,'Wi-Fi kablosuz yerel ağ bağlantısı sağlar.',true),
('Teknoloji','Bir web adresinin başındaki HTTPS neyi ifade eder?','["Güvenli HTTP bağlantısı","Görüntü formatı","Veritabanı dili","Kablosuz ağ standardı"]'::jsonb,0,'HTTPS, HTTP iletişiminin TLS ile korunmuş hâlidir.',true),
('Teknoloji','Bilgisayarda verileri uzun süre saklamak için kullanılan donanımlardan biri hangisidir?','["RAM","SSD","CPU","GPU"]'::jsonb,1,'SSD kalıcı veri depolama birimidir.',true),
('Edebiyat & Sanat','Don Kişot''un yazarı Miguel de Cervantes hangi ülkedendir?','["İtalya","İspanya","Portekiz","Fransa"]'::jsonb,1,'Miguel de Cervantes İspanyol yazardır.',true),
('Edebiyat & Sanat','Yıldızlı Gece tablosunu kim yapmıştır?','["Claude Monet","Vincent van Gogh","Pablo Picasso","Salvador Dali"]'::jsonb,1,'Yıldızlı Gece Vincent van Gogh''un eseridir.',true),
('Edebiyat & Sanat','İnce Memed romanının yazarı kimdir?','["Orhan Kemal","Yaşar Kemal","Kemal Tahir","Sabahattin Ali"]'::jsonb,1,'İnce Memed Yaşar Kemal''in romanıdır.',true),
('Müzik','Opera sanatında solistin söylediği ezgili bölüme ne denir?','["Aria","Ritim","Koro","Konçerto"]'::jsonb,0,'Aria operada solistin seslendirdiği ezgili bölümdür.',true),
('Müzik','Flamenko hangi İspanyol bölgesiyle özellikle ilişkilidir?','["Katalonya","Endülüs","Bask","Galiçya"]'::jsonb,1,'Flamenko özellikle Endülüs kültürüyle ilişkilidir.',true),
('Müzik','Saksafonun sesi hangi yolla üretilir?','["Yayla titreştirerek","Kamışlı ağızlıkla üfleyerek","Tuşlara vurarak","Tellere dokunarak"]'::jsonb,1,'Saksafon kamışlı ağızlıkla üflenen bir çalgıdır.',true),
('Spor','Golfte par terimi neyi ifade eder?','["Oyuncu sayısını","Bir çukur için öngörülen vuruş sayısını","Topun ağırlığını","Saha uzunluğunu"]'::jsonb,1,'Par bir çukuru tamamlamak için öngörülen vuruş sayısıdır.',true),
('Spor','Boks müsabakalarının yapıldığı alanın adı nedir?','["Pist","Ring","Kort","Saha"]'::jsonb,1,'Boks karşılaşmaları ring adı verilen alanda yapılır.',true),
('Dünya Kültürü','Geleneksel kilt giysisi hangi ülkeyle özdeşleşmiştir?','["İskoçya","İrlanda","Galler","İzlanda"]'::jsonb,0,'Kilt İskoç kültürüyle özdeşleşmiştir.',true),
('Dünya Kültürü','Maasai toplulukları ağırlıklı olarak hangi bölgede yaşar?','["Doğu Afrika","Kuzey Avrupa","Orta Asya","Güney Amerika"]'::jsonb,0,'Maasai halkı Kenya ve Tanzanya''da yaşar.',true),
('Yemek Kültürü','Humusun ana malzemesi hangisidir?','["Mercimek","Nohut","Kuru fasulye","Bezelye"]'::jsonb,1,'Humusun temel malzemesi nohuttur.',true),
('Yemek Kültürü','Geleneksel İtalyan risottosunda temel tahıl hangisidir?','["Bulgur","Arpa","Pirinç","Kinoa"]'::jsonb,2,'Risotto pirinçle hazırlanan İtalyan yemeğidir.',true)
on conflict (question) do update set category=excluded.category,options=excluded.options,correct_index=excluded.correct_index,explanation=excluded.explanation,is_active=true;

do $$
declare n integer;
begin
 select count(*) into n from public.quiz_questions where is_active=true;
 if n <> 250 then raise exception 'Expected 250 active quiz questions, found %', n; end if;
end $$;
