-- Final 50 additional Turkish general-knowledge questions.
-- Together with migrations 0021, 0022 and 0023 this creates a 250-question pool.
insert into public.quiz_questions (category,question,options,correct_index,explanation,is_active)
values
('Türkiye','Türkiye''nin en batı ucu hangi burundur?','["İnceburun","Anamur Burnu","Avlaka Burnu","Bozburun"]'::jsonb,2,'Türkiye''nin en batı ucu Gökçeada''daki Avlaka Burnu''dur.',true),
('Türkiye','Anıtkabir hangi tepede yer alır?','["Rasattepe","Dikmen Tepesi","Çankaya Tepesi","Etlik Tepesi"]'::jsonb,0,'Anıtkabir Ankara''daki Rasattepe''de inşa edilmiştir.',true),
('Türkiye','Yedigöller Milli Parkı hangi ilimizdedir?','["Bolu","Karabük","Bartın","Düzce"]'::jsonb,0,'Yedigöller Milli Parkı Bolu sınırları içindedir.',true),
('Türkiye','Türkiye''nin plaka kodu 35 olan ili hangisidir?','["Adana","İzmir","Bursa","Antalya"]'::jsonb,1,'35 plaka kodu İzmir''e aittir.',true),
('Tarih','Ay''a ilk ayak basan insan kimdir?','["Yuri Gagarin","Neil Armstrong","Buzz Aldrin","Michael Collins"]'::jsonb,1,'Neil Armstrong 1969''da Ay''a ilk ayak basan insandır.',true),
('Tarih','Mısır piramitlerinden en büyüğü hangisidir?','["Mikerinos","Keops","Kefren","Sakkara"]'::jsonb,1,'Keops Piramidi Giza''daki en büyük piramittir.',true),
('Tarih','Titanik hangi yıl batmıştır?','["1916","1920","1912","1908"]'::jsonb,2,'Titanik 1912 yılında batmıştır.',true),
('Tarih','Osmanlı Devleti''nin ilk büyük başkenti hangisidir?','["İstanbul","Konya","Edirne","Bursa"]'::jsonb,3,'Bursa Osmanlı''nın ilk büyük başkentidir.',true),
('Tarih','Amerika''ya 1492 seferiyle ulaşan denizci kimdir?','["James Cook","Kristof Kolomb","Ferdinand Macellan","Vasco da Gama"]'::jsonb,1,'Kristof Kolomb 1492''de Atlantik''i geçerek Karayipler''e ulaştı.',true),
('Tarih','Kadeş Antlaşması hangi iki uygarlık arasında imzalanmıştır?','["Roma ve Yunan","Hitit ve Mısır","Pers ve Çin","Asur ve Babil"]'::jsonb,1,'Kadeş Antlaşması Hititler ile Mısırlılar arasında yapıldı.',true),
('Coğrafya','Sahra Çölü hangi kıtadadır?','["Asya","Güney Amerika","Avustralya","Afrika"]'::jsonb,3,'Sahra Çölü Kuzey Afrika''da yer alır.',true),
('Coğrafya','Pisa Kulesi hangi ülkededir?','["İspanya","Yunanistan","Fransa","İtalya"]'::jsonb,3,'Pisa Kulesi İtalya''dadır.',true),
('Coğrafya','Eyfel Kulesi hangi şehirdedir?','["Paris","Londra","Berlin","Roma"]'::jsonb,0,'Eyfel Kulesi Paris''tedir.',true),
('Coğrafya','Japonya''nın başkenti hangisidir?','["Yokohama","Kyoto","Osaka","Tokyo"]'::jsonb,3,'Tokyo Japonya''nın başkentidir.',true),
('Coğrafya','Dünyanın en büyük okyanusu hangisidir?','["Pasifik","Atlas","Arktik","Hint"]'::jsonb,0,'Pasifik Okyanusu dünyanın en büyük okyanusudur.',true),
('Bilim','Bir yılda artık yıl hariç kaç gün vardır?','["365","360","364","366"]'::jsonb,0,'Normal takvim yılında 365 gün vardır.',true),
('Bilim','Güneş''e en yakın gezegen hangisidir?','["Mars","Venüs","Dünya","Merkür"]'::jsonb,3,'Merkür Güneş''e en yakın gezegendir.',true),
('Bilim','Su deniz seviyesinde kaç derecede kaynar?','["80°C","110°C","90°C","100°C"]'::jsonb,3,'Saf su deniz seviyesinde 100°C''de kaynar.',true),
('Bilim','Dünyadaki en büyük memeli hangisidir?','["Afrika fili","Mavi balina","Zürafa","Beyaz köpekbalığı"]'::jsonb,1,'Mavi balina bilinen en büyük hayvandır.',true),
('Bilim','Oksijenin periyodik tablodaki simgesi nedir?','["Os","Au","N","O"]'::jsonb,3,'Oksijenin kimyasal simgesi O''dur.',true),
('Doğa','Karada yaşayan en hızlı hayvan hangisidir?','["At","Aslan","Çita","Leopar"]'::jsonb,2,'Çita kısa mesafede en hızlı kara hayvanıdır.',true),
('Doğa','Kutup ayıları doğal olarak hangi bölgede yaşar?','["Arktik","Antarktika","Patagonya","Himalayalar"]'::jsonb,0,'Kutup ayıları Arktik bölgesinde yaşar.',true),
('Doğa','Penguenlerin doğal yaşam alanı ağırlıklı olarak hangi yarımkürededir?','["Kuzey","Güney","Her iki kutup","Ekvator"]'::jsonb,1,'Penguen türleri doğal olarak Güney Yarımküre''de yaşar.',true),
('Doğa','Ağaçların yaşını tahmin etmekte hangi yapı incelenir?','["Yaprak damarları","Yıllık halkalar","Kök tüyleri","Çiçek sayısı"]'::jsonb,1,'Gövde halkaları ağaç yaşını tahmin etmeye yardımcı olur.',true),
('Doğa','Bukalemunların renk değiştirmesinde hangi yapı rol oynar?','["Tüyler","Deri hücreleri","Kemikler","Dişler"]'::jsonb,1,'Bukalemun derisindeki özel hücre katmanları renk değişimini sağlar.',true),
('Teknoloji','Bilgisayarın merkezi işlem biriminin kısaltması hangisidir?','["GPU","CPU","RAM","USB"]'::jsonb,1,'CPU merkezi işlem birimidir.',true),
('Teknoloji','QR kısaltmasının açılımı nedir?','["Quick Response","Quality Register","Query Route","Quantum Read"]'::jsonb,0,'QR, Quick Response anlamına gelir.',true),
('Teknoloji','Bluetooth temel olarak ne sağlar?','["Kısa mesafeli kablosuz bağlantı","Uydu navigasyonu","Kablolu internet","Görüntü sıkıştırma"]'::jsonb,0,'Bluetooth yakın cihazlar arasında kablosuz iletişim sağlar.',true),
('Teknoloji','GPS konum belirlemek için hangi altyapıdan yararlanır?','["Denizaltı kabloları","Uydular","Radyo teleskopları","Baz istasyonları"]'::jsonb,1,'GPS uydu sinyallerinden yararlanır.',true),
('Teknoloji','İkili sayı sisteminde hangi rakamlar kullanılır?','["0 ve 1","1 ve 2","0''dan 7''ye","0''dan 9''a"]'::jsonb,0,'İkili sistem yalnızca 0 ve 1 kullanır.',true),
('Edebiyat & Sanat','Mona Lisa tablosunun ressamı kimdir?','["Raphael","Van Gogh","Michelangelo","Leonardo da Vinci"]'::jsonb,3,'Mona Lisa Leonardo da Vinci''nin eseridir.',true),
('Edebiyat & Sanat','Çığlık tablosu hangi ressamla özdeşleşmiştir?','["Edvard Munch","Salvador Dali","Paul Gauguin","Henri Matisse"]'::jsonb,0,'Çığlık Edvard Munch''un eseridir.',true),
('Edebiyat & Sanat','Sefiller romanının yazarı kimdir?','["Alexandre Dumas","Jules Verne","Balzac","Victor Hugo"]'::jsonb,3,'Sefiller Victor Hugo''nun romanıdır.',true),
('Edebiyat & Sanat','Romeo ve Juliet oyununun yazarı kimdir?','["Victor Hugo","William Shakespeare","Lev Tolstoy","Charles Dickens"]'::jsonb,1,'Romeo ve Juliet Shakespeare''in trajedisidir.',true),
('Edebiyat & Sanat','Küçük Prens kitabının yazarı kimdir?','["Antoine de Saint-Exupéry","Roald Dahl","Hans Christian Andersen","J.K. Rowling"]'::jsonb,0,'Küçük Prens, Antoine de Saint-Exupéry tarafından yazılmıştır.',true),
('Müzik','Standart piyanoda kaç tuş bulunur?','["76","80","88","92"]'::jsonb,2,'Standart piyanoda 88 tuş bulunur.',true),
('Müzik','Eurovision 2003''ü Türkiye adına kim kazandı?','["Hadise","Tarkan","Sertab Erener","Şebnem Ferah"]'::jsonb,2,'Sertab Erener 2003''te yarışmayı kazandı.',true),
('Müzik','Bohemian Rhapsody hangi gruba aittir?','["The Rolling Stones","Pink Floyd","Queen","AC/DC"]'::jsonb,2,'Bohemian Rhapsody Queen grubunun şarkısıdır.',true),
('Müzik','Dört Mevsim konçertolarının bestecisi kimdir?','["Vivaldi","Chopin","Schubert","Debussy"]'::jsonb,0,'Dört Mevsim Antonio Vivaldi''nin eseridir.',true),
('Müzik','Bir orkestrayı yöneten kişiye ne denir?','["Solist","Besteci","Orkestra şefi","Librettist"]'::jsonb,2,'Orkestra şefi müzisyenleri yönetir.',true),
('Spor','Bir futbol maçında hat-trick ne demektir?','["Tek maçta üç gol atmak","Üç sarı kart görmek","Üç asist yapmak","Üç penaltı kurtarmak"]'::jsonb,0,'Hat-trick bir maçta üç gol atmaktır.',true),
('Spor','Satranç tahtasında toplam kaç kare vardır?','["56","64","72","48"]'::jsonb,1,'Satranç tahtası 8''e 8, toplam 64 karedir.',true),
('Spor','Voleybolda normal set kaç sayıya ulaşınca kazanılır?','["15","21","25","30"]'::jsonb,2,'İlk dört sette en az iki farkla 25 sayı gerekir.',true),
('Spor','Olimpiyat Oyunları normalde kaç yılda bir düzenlenir?','["2","3","4","5"]'::jsonb,2,'Olimpiyatların yaz ve kış organizasyonları kendi döngülerinde dört yılda birdir.',true),
('Spor','Tour de France hangi spor dalındadır?','["Atletizm","Bisiklet","Yüzme","Ralli"]'::jsonb,1,'Tour de France yol bisikleti yarışıdır.',true),
('Dünya Kültürü','Holi renk festivali en çok hangi ülkede kutlanır?','["Hindistan","Japonya","Mısır","Norveç"]'::jsonb,0,'Holi özellikle Hindistan''da kutlanır.',true),
('Dünya Kültürü','Oktoberfest hangi Alman şehrinde düzenlenir?','["Berlin","Münih","Hamburg","Köln"]'::jsonb,1,'Oktoberfest Münih''te düzenlenir.',true),
('Dünya Kültürü','Kimono hangi ülkenin geleneksel giysisidir?','["Çin","Japonya","Vietnam","Tayland"]'::jsonb,1,'Kimono Japon geleneksel giysisidir.',true),
('Dünya Kültürü','Angkor Wat hangi ülkededir?','["Laos","Kamboçya","Myanmar","Nepal"]'::jsonb,1,'Angkor Wat Kamboçya''dadır.',true),
('Yemek Kültürü','Paella hangi ülkenin yemeğidir?','["İspanya","İtalya","Fransa","Portekiz"]'::jsonb,0,'Paella İspanya''nın Valensiya bölgesiyle özdeşleşmiştir.',true)
on conflict (question) do update set category=excluded.category,options=excluded.options,correct_index=excluded.correct_index,explanation=excluded.explanation,is_active=true;

do $$
declare n integer;
begin
 select count(*) into n from public.quiz_questions where is_active=true;
 if n <> 250 then raise exception 'Expected 250 active quiz questions, found %', n; end if;
end $$;
