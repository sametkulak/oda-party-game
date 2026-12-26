-- Replace the initial 20 Quick Quiz questions with 100 Turkish general knowledge questions.
-- Backward-compatible: preserves old rows via is_active = false so existing quiz_answers FKs remain intact.

alter table public.quiz_questions
  add column if not exists is_active boolean not null default true;

update public.quiz_questions set is_active = false;

insert into public.quiz_questions (category, question, options, correct_index, explanation, is_active) values
('Türkiye', 'Türkiye''nin yüzölçümü bakımından en büyük ili hangisidir?', '["Erzurum", "Ankara", "Sivas", "Konya"]'::jsonb, 3, 'Konya, yaklaşık 40 bin km² yüzölçümüyle Türkiye''nin en büyük ilidir.', true),
('Türkiye', 'Türkiye''nin en büyük gölü hangisidir?', '["Tuz Gölü", "Van Gölü", "Beyşehir Gölü", "Eğirdir Gölü"]'::jsonb, 1, 'Van Gölü, Türkiye''nin en büyük gölü ve dünyanın en büyük sodalı gölüdür.', true),
('Türkiye', 'İstiklal Marşı''nın şairi kimdir?', '["Mehmet Akif Ersoy", "Ziya Gökalp", "Yahya Kemal", "Namık Kemal"]'::jsonb, 0, 'İstiklal Marşı, Mehmet Akif Ersoy tarafından yazılmıştır.', true),
('Türkiye', 'Türkiye''nin en yüksek dağı hangisidir?', '["Kaçkar Dağı", "Erciyes Dağı", "Ağrı Dağı", "Süphan Dağı"]'::jsonb, 2, 'Ağrı Dağı, 5.137 metre yüksekliğiyle Türkiye''nin en yüksek zirvesidir.', true),
('Türkiye', 'Türkiye''nin başkentinin Ankara olduğu yıl hangisidir?', '["1919", "1923", "1920", "1925"]'::jsonb, 1, 'Ankara, 13 Ekim 1923''te Türkiye''nin başkenti ilan edilmiştir.', true),
('Türkiye', 'Pamukkale travertenleri hangi ilimizdedir?', '["Denizli", "Manisa", "Muğla", "Aydın"]'::jsonb, 0, 'Pamukkale travertenleri ve Hierapolis Antik Kenti Denizli''dedir.', true),
('Türkiye', 'Efes Antik Kenti hangi ilimizdedir?', '["Aydın", "Balıkesir", "Muğla", "İzmir"]'::jsonb, 3, 'Efes Antik Kenti, İzmir''in Selçuk ilçesinde yer alır.', true),
('Türkiye', 'Kapadokya''nın peri bacalarıyla ünlü merkezi hangi ildedir?', '["Aksaray", "Niğde", "Nevşehir", "Kayseri"]'::jsonb, 2, 'Kapadokya''nın merkezi Göreme, Ürgüp ve Avanos ile Nevşehir''dedir.', true),
('Türkiye', 'Türkiye''nin en batı ucu hangisidir?', '["Sinop İnceburun", "Anamur Burnu", "Avlaka Burnu", "Bozburun"]'::jsonb, 2, 'Türkiye''nin en batı ucu Gökçeada''daki Avlaka Burnu''dur.', true),
('Türkiye', 'Türkiye''nin plaka kodu 35 olan ili hangisidir?', '["Adana", "İzmir", "Bursa", "Antalya"]'::jsonb, 1, '35 plaka kodu İzmir''e aittir.', true),
('Türkiye', 'Anıtkabir hangi tepede yer almaktadır?', '["Rasattepe", "Dikmen Tepesi", "Çankaya Tepesi", "Etlik Tepesi"]'::jsonb, 0, 'Anıtkabir, Ankara''daki Rasattepe''de inşa edilmiştir.', true),
('Türkiye', 'Türkiye''de ''Yedi Göller Milli Parkı'' hangi ilimizdedir?', '["Bolu", "Karabük", "Bartın", "Düzce"]'::jsonb, 0, 'Yedigöller Milli Parkı, Bolu il sınırları içindedir.', true),
('Tarih', 'İstanbul hangi yılda fethedilmiştir?', '["1461", "1451", "1492", "1453"]'::jsonb, 3, 'İstanbul, 29 Mayıs 1453''te Fatih Sultan Mehmet tarafından fethedilmiştir.', true),
('Tarih', 'Amerika kıtasını 1492''de Avrupa''ya tanıtan denizci kimdir?', '["James Cook", "Kristof Kolomb", "Ferdinand Macellan", "Vasco da Gama"]'::jsonb, 1, 'Kristof Kolomb, 1492''de Atlantik''i geçerek Amerika''ya ulaşmıştır.', true),
('Tarih', 'Tarihteki ilk yazılı barış antlaşması hangisidir?', '["Versay Antlaşması", "Lozan Antlaşması", "Westphalia Antlaşması", "Kadeş Antlaşması"]'::jsonb, 3, 'Hititler ve Mısırlılar arasında imzalanan Kadeş Antlaşması bilinen ilk yazılı barış antlaşmasıdır.', true),
('Tarih', 'Mısır piramitlerinden en büyüğü hangisidir?', '["Mikerinos Piramidi", "Keops Piramidi", "Kefren Piramidi", "Sakkara Piramidi"]'::jsonb, 1, 'Keops (Büyük) Piramidi, Giza''daki en büyük piramittir.', true),
('Tarih', 'Türkiye Cumhuriyeti''nin ilk Cumhurbaşkanı kimdir?', '["İsmet İnönü", "Mustafa Kemal Atatürk", "Celal Bayar", "Kazım Karabekir"]'::jsonb, 1, 'Mustafa Kemal Atatürk, 29 Ekim 1923''te ilk Cumhurbaşkanı seçilmiştir.', true),
('Tarih', 'Berlin Duvarı hangi yılda yıkılmıştır?', '["1985", "1991", "1987", "1989"]'::jsonb, 3, 'Berlin Duvarı, 9 Kasım 1989''da yıkılmıştır.', true),
('Tarih', 'Matbaayı Avrupa''da yaygınlaştıran mucit kimdir?', '["Nikola Tesla", "Thomas Edison", "Leonardo da Vinci", "Johannes Gutenberg"]'::jsonb, 3, 'Johannes Gutenberg, hareketli harfli matbaayı 15. yüzyılda Avrupa''da geliştirdi.', true),
('Tarih', 'Titanik gemisi hangi yılda batmıştır?', '["1916", "1920", "1912", "1908"]'::jsonb, 2, 'RMS Titanik, 15 Nisan 1912''de buzdağına çarparak batmıştır.', true),
('Tarih', 'Dünyanın en eski anıtsal tapınak kompleksi sayılan Göbeklitepe hangi ilimizdedir?', '["Diyarbakır", "Mardin", "Gaziantep", "Şanlıurfa"]'::jsonb, 3, 'Göbeklitepe, Şanlıurfa ilinde yer almaktadır.', true),
('Tarih', 'Osmanlı Devleti''nin ilk başkenti olarak genellikle hangi şehir kabul edilir?', '["İstanbul", "Konya", "Edirne", "Bursa"]'::jsonb, 3, 'Bursa, 1326''da fethedilerek Osmanlı Devleti''nin ilk büyük başkenti olmuştur.', true),
('Tarih', 'Rönesans hareketi hangi ülkede başlamıştır?', '["İngiltere", "Fransa", "İtalya", "Almanya"]'::jsonb, 2, 'Rönesans, 14. yüzyılda İtalya''da başlamıştır.', true),
('Tarih', 'Ay''a ilk ayak basan insan kimdir?', '["Yuri Gagarin", "Neil Armstrong", "Buzz Aldrin", "Michael Collins"]'::jsonb, 1, 'Neil Armstrong, 1969''da Apollo 11 göreviyle Ay''a ilk ayak basan insandır.', true),
('Coğrafya', 'Japonya''nın başkenti hangisidir?', '["Yokohama", "Kyoto", "Osaka", "Tokyo"]'::jsonb, 3, 'Tokyo, Japonya''nın başkentidir.', true),
('Coğrafya', 'Afrika kıtasından geçen ve dünyanın en uzun nehirlerinden biri olan nehir hangisidir?', '["Tuna", "Nil", "Volga", "Fırat"]'::jsonb, 1, 'Nil Nehri, Afrika''nın ve dünyanın en uzun nehirlerinden biridir.', true),
('Coğrafya', 'Eyfel Kulesi hangi şehirde bulunur?', '["Paris", "Londra", "Berlin", "Roma"]'::jsonb, 0, 'Eyfel Kulesi, Fransa''nın başkenti Paris''tedir.', true),
('Coğrafya', 'Avustralya''nın başkenti hangisidir?', '["Melbourne", "Perth", "Canberra", "Sidney"]'::jsonb, 2, 'Birçok kişi Sidney sansa da Avustralya''nın başkenti Canberra''dır.', true),
('Coğrafya', 'Dünyanın en büyük okyanusu hangisidir?', '["Büyük (Pasifik) Okyanus", "Atlas Okyanusu", "Arktik Okyanusu", "Hint Okyanusu"]'::jsonb, 0, 'Pasifik (Büyük) Okyanus, dünya yüzeyinin yaklaşık üçte birini kaplar.', true),
('Coğrafya', 'Kanada''nın başkenti hangisidir?', '["Toronto", "Montreal", "Ottawa", "Vancouver"]'::jsonb, 2, 'Kanada''nın başkenti Ottawa''dır.', true),
('Coğrafya', 'Sahra Çölü hangi kıtada yer alır?', '["Asya", "Güney Amerika", "Avustralya", "Afrika"]'::jsonb, 3, 'Sahra Çölü, Kuzey Afrika''da yer alan dünyanın en büyük sıcak çölüdür.', true),
('Coğrafya', 'Machu Picchu antik kenti hangi ülkededir?', '["Brezilya", "Meksika", "Peru", "Şili"]'::jsonb, 2, 'İnka uygarlığına ait Machu Picchu, Peru''daki And Dağları''ndadır.', true),
('Coğrafya', 'Brezilya''da konuşulan resmi dil hangisidir?', '["İspanyolca", "İtalyanca", "Portekizce", "Fransızca"]'::jsonb, 2, 'Güney Amerika''daki çoğu ülkenin aksine Brezilya''nın resmi dili Portekizce''dir.', true),
('Coğrafya', 'Dünyanın en küçük ülkesi hangisidir?', '["Liechtenstein", "San Marino", "Vatikan", "Monako"]'::jsonb, 2, 'Vatikan, hem yüzölçümü hem nüfus açısından dünyanın en küçük ülkesidir.', true),
('Coğrafya', 'Everest Dağı hangi kıtadadır?', '["Afrika", "Avrupa", "Asya", "Kuzey Amerika"]'::jsonb, 2, 'Everest Dağı, Asya''da Nepal-Çin sınırındaki Himalayalar''dadır.', true),
('Coğrafya', 'Pisa Kulesi hangi ülkededir?', '["İspanya", "Yunanistan", "Fransa", "İtalya"]'::jsonb, 3, 'Eğik duruşuyla ünlü Pisa Kulesi, İtalya''nın Pisa şehrindedir.', true),
('Sinema & Dizi', 'Hababam Sınıfı''nda ''İnek Şaban'' karakterini kim canlandırmıştır?', '["Halit Akçatepe", "Tarık Akan", "Şener Şen", "Kemal Sunal"]'::jsonb, 3, 'İnek Şaban rolüyle hafızalara kazınan usta oyuncu Kemal Sunal''dır.', true),
('Sinema & Dizi', 'Yüzüklerin Efendisi üçlemesinin yönetmeni kimdir?', '["Christopher Nolan", "Peter Jackson", "James Cameron", "Steven Spielberg"]'::jsonb, 1, 'Yüzüklerin Efendisi üçlemesi Peter Jackson tarafından yönetilmiştir.', true),
('Sinema & Dizi', 'Harry Potter''ın okuduğu büyücülük okulunun adı nedir?', '["Durmstrang", "Hogwarts", "Beauxbatons", "Ilvermorny"]'::jsonb, 1, 'Harry Potter ve arkadaşları Hogwarts Cadılık ve Büyücülük Okulu''nda okur.', true),
('Sinema & Dizi', 'Avatar ve Titanik filmlerinin yönetmeni kimdir?', '["Ridley Scott", "James Cameron", "George Lucas", "Martin Scorsese"]'::jsonb, 1, 'Hem Titanik hem de Avatar, James Cameron imzalıdır.', true),
('Sinema & Dizi', 'Breaking Bad dizisindeki kimya öğretmeninin adı nedir?', '["Jesse Pinkman", "Hank Schrader", "Walter White", "Saul Goodman"]'::jsonb, 2, 'Dizinin ana karakteri Walter White''tır (Heisenberg).', true),
('Sinema & Dizi', 'Oscar (Akademi) Ödülleri hangi ülkede verilir?', '["Fransa", "ABD", "İngiltere", "Kanada"]'::jsonb, 1, 'Akademi Ödülleri her yıl ABD''nin Los Angeles şehrinde düzenlenir.', true),
('Sinema & Dizi', 'Star Wars (Yıldız Savaşları) serisinde Luke Skywalker''ın babası kimdir?', '["Obi-Wan Kenobi", "Darth Vader", "Yoda", "Han Solo"]'::jsonb, 1, 'Darth Vader (Anakin Skywalker), Luke''un babasıdır.', true),
('Sinema & Dizi', 'Aslan Kral filmindeki ana karakter yavru aslanın adı nedir?', '["Timon", "Mufasa", "Scar", "Simba"]'::jsonb, 3, 'Aslan Kral''ın başkahramanı Simba''dır.', true),
('Sinema & Dizi', 'SüngerBob KarePantolon''un en yakın arkadaşı hangi deniz canlısıdır?', '["Ariel (Denizkızı)", "Dory (Mavi tang)", "Patrick (Deniz yıldızı)", "Nemo (Palyaço balığı)"]'::jsonb, 2, 'SüngerBob''un en yakın arkadaşı deniz yıldızı Patrick Yıldız''dır.', true),
('Sinema & Dizi', 'La Casa de Papel dizisindeki soygun ekibi üyelerinin takma adları neyle ilgilidir?', '["Hayvanlarla", "Mevsimlerle", "Şehirlerle", "Renklerle"]'::jsonb, 2, 'Ekip üyeleri Tokyo, Berlin, Nairobi, Rio gibi şehir isimlerini kullanır.', true),
('Müzik', 'Eurovision''u 2003 yılında Türkiye''ye kazandıran şarkıcı kimdir?', '["Hadise", "Tarkan", "Şebnem Ferah", "Sertab Erener"]'::jsonb, 3, 'Sertab Erener, ''Everyway That I Can'' şarkısıyla 2003 Eurovision''unu kazandı.', true),
('Müzik', 'Standart bir piyanoda kaç adet tuş bulunur?', '["96", "64", "76", "88"]'::jsonb, 3, 'Standart bir akustik piyanoda 52 beyaz ve 36 siyah olmak üzere 88 tuş vardır.', true),
('Müzik', 'Türk müziğinde ''Megastar'' lakabıyla anılan sanatçı kimdir?', '["Mustafa Sandal", "Tarkan", "Murat Boz", "Kenan Doğulu"]'::jsonb, 1, 'Tarkan, Türkiye''de ''Megastar'' lakabıyla tanınır.', true),
('Müzik', 'Standart bir klasik gitarda kaç tel vardır?', '["4", "6", "7", "5"]'::jsonb, 1, 'Standart bir klasik veya akustik gitarda 6 tel bulunur.', true),
('Müzik', '9. Senfoni''nin ünlü bestecisi kimdir?', '["Mozart", "Chopin", "Bach", "Beethoven"]'::jsonb, 3, 'Ünlü 9. Senfoni, Ludwig van Beethoven''ın başyapıtıdır.', true),
('Müzik', 'The Beatles grubu hangi ülkeden çıkmıştır?', '["Kanada", "ABD", "İrlanda", "İngiltere"]'::jsonb, 3, 'The Beatles, İngiltere''nin Liverpool şehrinde kurulmuştur.', true),
('Müzik', 'Müzik notalarında ''Do'' notasından hemen sonra gelen nota hangisidir?', '["Fa", "Re", "Mi", "Sol"]'::jsonb, 1, 'Nota sırası Do, Re, Mi, Fa, Sol, La, Si şeklindedir.', true),
('Müzik', '''Bohemian Rhapsody'' şarkısı hangi rock grubuna aittir?', '["The Rolling Stones", "Pink Floyd", "Queen", "AC/DC"]'::jsonb, 2, 'Bohemian Rhapsody, Freddie Mercury''nin solisti olduğu Queen''in ikonik şarkısıdır.', true),
('Spor', 'Futbolda bir takım sahaya kaç oyuncuyla çıkar?', '["9", "11", "12", "10"]'::jsonb, 1, 'Futbolda her takım 1 kaleci ve 10 saha oyuncusuyla, toplam 11 kişiyle oynar.', true),
('Spor', 'Olimpiyat halkaları kaç tanedir?', '["6", "5", "4", "7"]'::jsonb, 1, 'Olimpiyat bayrağında beş kıtayı simgeleyen 5 iç içe halka bulunur.', true),
('Spor', 'Basketbolda bir maçta sahada aynı anda bir takımdan kaç oyuncu bulunur?', '["7", "5", "6", "4"]'::jsonb, 1, 'Basketbolda her takım sahada aynı anda 5 oyuncuyla mücadele eder.', true),
('Spor', 'Voleybolda bir seti kazanmak için (karar seti hariç) normalde kaç sayı gerekir?', '["30", "25", "21", "15"]'::jsonb, 1, 'Voleybolda ilk dört sette en az 2 sayı farkla 25 sayıya ulaşan seti kazanır.', true),
('Spor', 'Bir maraton koşusunun resmi mesafesi yaklaşık kaç kilometredir?', '["50 km", "21,1 km", "42,2 km", "30 km"]'::jsonb, 2, 'Resmi maraton mesafesi 42,195 kilometredir.', true),
('Spor', 'Dünyanın en ünlü dört tenis turnuvasına verilen ortak ad nedir?', '["Grand Slam", "Masters Cup", "Triple Crown", "Premier League"]'::jsonb, 0, 'Avustralya Açık, Roland-Garros, Wimbledon ve ABD Açık Grand Slam turnuvalarıdır.', true),
('Spor', 'Satranç tahtasında toplam kaç kare vardır?', '["56", "64", "72", "48"]'::jsonb, 1, 'Satranç tahtası 8x8 boyutlarında toplam 64 kareden oluşur.', true),
('Spor', 'Futbolda penaltı noktası kale çizgisinden kaç metre uzaktadır?', '["11 metre", "15 metre", "9 metre", "13 metre"]'::jsonb, 0, 'Penaltı noktası kale çizgisinden tam 11 metre uzaklıktadır.', true),
('Spor', 'UEFA Şampiyonlar Ligi''ni en fazla kazanan kulüp hangisidir?', '["Barcelona", "Real Madrid", "Bayern Münih", "AC Milan"]'::jsonb, 1, 'Real Madrid, Şampiyonlar Ligi tarihinin en çok kupa kazanan takımıdır.', true),
('Spor', '2024 Yaz Olimpiyatları hangi şehirde düzenlenmiştir?', '["Tokyo", "Los Angeles", "Londra", "Paris"]'::jsonb, 3, '2024 Yaz Olimpiyat Oyunları Fransa''nın başkenti Paris''te yapılmıştır.', true),
('Edebiyat & Sanat', '''Mona Lisa'' tablosu hangi ressama aittir?', '["Raphael", "Van Gogh", "Michelangelo", "Leonardo da Vinci"]'::jsonb, 3, 'Mona Lisa, Leonardo da Vinci''nin Paris''teki Louvre Müzesi''nde sergilenen eseridir.', true),
('Edebiyat & Sanat', '''Kürk Mantolu Madonna'' romanının yazarı kimdir?', '["Peyami Safa", "Orhan Pamuk", "Yaşar Kemal", "Sabahattin Ali"]'::jsonb, 3, 'Kürk Mantolu Madonna, Sabahattin Ali''nin en ünlü romanlarından biridir.', true),
('Edebiyat & Sanat', '''Yıldızlı Gece'' tablosunun ressamı kimdir?', '["Salvador Dali", "Claude Monet", "Pablo Picasso", "Vincent van Gogh"]'::jsonb, 3, 'Yıldızlı Gece, Vincent van Gogh''un 1889 tarihli dünyaca ünlü tablosudur.', true),
('Edebiyat & Sanat', '''İnce Memed'' romanının yazarı kimdir?', '["Kemal Tahir", "Aziz Nesin", "Orhan Kemal", "Yaşar Kemal"]'::jsonb, 3, 'Çukurova destanı İnce Memed, Yaşar Kemal''in eseridir.', true),
('Edebiyat & Sanat', '''Romeo ve Juliet'' oyununun yazarı kimdir?', '["Victor Hugo", "William Shakespeare", "Lev Tolstoy", "Charles Dickens"]'::jsonb, 1, 'Romeo ve Juliet, William Shakespeare''in ünlü trajedisidir.', true),
('Edebiyat & Sanat', 'Nobel Edebiyat Ödülü''nü kazanan ilk Türk yazar kimdir?', '["Elif Şafak", "Orhan Pamuk", "Oğuz Atay", "Yaşar Kemal"]'::jsonb, 1, 'Orhan Pamuk, 2006 yılında Nobel Edebiyat Ödülü''nü kazanmıştır.', true),
('Edebiyat & Sanat', '''Sefiller'' romanının yazarı kimdir?', '["Alexandre Dumas", "Jules Verne", "Honoré de Balzac", "Victor Hugo"]'::jsonb, 3, 'Sefiller, Fransız yazar Victor Hugo''nun başyapıtıdır.', true),
('Edebiyat & Sanat', '''Suç ve Ceza'' romanı hangi ünlü yazara aittir?', '["Nikolay Gogol", "Lev Tolstoy", "Fyodor Dostoyevski", "Anton Çehov"]'::jsonb, 2, 'Suç ve Ceza, Fyodor Dostoyevski tarafından yazılmıştır.', true),
('Edebiyat & Sanat', '''Kaplumbağa Terbiyecisi'' tablosu hangi Türk ressama aittir?', '["İbrahim Çallı", "Abidin Dino", "Şeker Ahmet Paşa", "Osman Hamdi Bey"]'::jsonb, 3, 'Kaplumbağa Terbiyecisi, Osman Hamdi Bey''in 1906 tarihli eseridir.', true),
('Edebiyat & Sanat', '''Küçük Prens'' kitabının yazarı kimdir?', '["Antoine de Saint-Exupéry", "Roald Dahl", "Hans Christian Andersen", "J.K. Rowling"]'::jsonb, 0, 'Küçük Prens, Fransız yazar ve pilot Antoine de Saint-Exupéry tarafından yazılmıştır.', true),
('Yemek & Kültür', 'Hangi şehir baklavasıyla dünyaca ünlüdür?', '["Bursa", "Gaziantep", "Kayseri", "Adana"]'::jsonb, 1, 'Gaziantep baklavası AB tescilli coğrafi işarete sahip dünyaca ünlü bir tatlıdır.', true),
('Yemek & Kültür', 'Suşi hangi ülkenin geleneksel yemeğidir?', '["Japonya", "Tayland", "Güney Kore", "Çin"]'::jsonb, 0, 'Suşi, Japon mutfağının en bilinen yemeklerinden biridir.', true),
('Yemek & Kültür', 'Pizza ve makarnasıyla ünlü ülke hangisidir?', '["İtalya", "İspanya", "Yunanistan", "Fransa"]'::jsonb, 0, 'Pizza ve makarna İtalyan mutfağının simge lezzetleridir.', true),
('Yemek & Kültür', 'Türk kahvesi yanında genellikle ne ikram edilir?', '["Ayran", "Limonata", "Süt", "Su ve lokum"]'::jsonb, 3, 'Geleneksel Türk kahvesi sunumunda yanında su ve genellikle lokum ikram edilir.', true),
('Yemek & Kültür', 'İskender kebabı hangi ilimizle özdeşleşmiştir?', '["Ankara", "Bursa", "Konya", "Erzurum"]'::jsonb, 1, 'İskender kebabı Bursa''nın en ünlü lezzetidir.', true),
('Yemek & Kültür', 'Taco ve burrito hangi ülkenin mutfağına aittir?', '["Meksika", "Brezilya", "İspanya", "Arjantin"]'::jsonb, 0, 'Taco ve burrito Meksika mutfağının popüler yemekleridir.', true),
('Yemek & Kültür', 'Kayseri mutfağının mantı dışında en ünlü lezzeti hangisidir?', '["Biber salçası", "Tantuni", "Künefe", "Pastırma"]'::jsonb, 3, 'Kayseri pastırması ve sucuğuyla Türkiye genelinde ün kazanmıştır.', true),
('Yemek & Kültür', 'Dünyada en çok tüketilen sıcak içeceklerden biri olan kahvenin çekirdeği aslında nedir?', '["Çiçek yaprağı", "Meyve çekirdeği", "Ağaç kabuğu", "Kök parçası"]'::jsonb, 1, 'Kahve çekirdeği, kahve ağacının kırmızı meyvesinin içindeki tohumdur.', true),
('Bilim & Doğa', 'Güneş''e en yakın gezegen hangisidir?', '["Mars", "Venüs", "Dünya", "Merkür"]'::jsonb, 3, 'Merkür, Güneş''e en yakın gezegendir.', true),
('Bilim & Doğa', 'Su deniz seviyesinde kaç santigrat derecede kaynar?', '["80°C", "110°C", "90°C", "100°C"]'::jsonb, 3, 'Saf su deniz seviyesinde (1 atm basınçta) 100°C''de kaynar.', true),
('Bilim & Doğa', 'Karada yaşayan en hızlı hayvan hangisidir?', '["At", "Aslan", "Çita", "Leopar"]'::jsonb, 2, 'Çita, kısa mesafede saatte 100 km''nin üzerine çıkabilen en hızlı kara hayvanıdır.', true),
('Bilim & Doğa', 'Dünyadaki en büyük memeli hayvan hangisidir?', '["Afrika fili", "Mavi balina", "Zürafa", "Beyaz köpekbalığı"]'::jsonb, 1, 'Mavi balina, Dünya''da yaşamış bilinen en büyük canlıdır.', true),
('Bilim & Doğa', 'Periyodik tabloda ''O'' simgesi hangi elementi gösterir?', '["Osmiyum", "Altın", "Azot", "Oksijen"]'::jsonb, 3, 'O simgesi oksijen elementine aittir.', true),
('Bilim & Doğa', 'Bir yılda normalde (artık yıl hariç) kaç gün vardır?', '["365", "360", "364", "366"]'::jsonb, 0, 'Normal bir takvim yılında 365 gün, artık yıllarda ise 366 gün bulunur.', true),
('Bilim & Doğa', 'İnsan vücudundaki en büyük organ hangisidir?', '["Akciğer", "Karaciğer", "Kalp", "Deri"]'::jsonb, 3, 'Deri, hem yüzey alanı hem ağırlık açısından insan vücudunun en büyük organıdır.', true),
('Bilim & Doğa', 'Kutup ayıları doğal olarak hangi bölgede yaşar?', '["Arktik (Kuzey Kutbu)", "Antarktika (Güney Kutbu)", "Patagonya", "Himalayalar"]'::jsonb, 0, 'Kutup ayıları Kuzey Kutbu (Arktik) çevresinde yaşar; penguenler ise Güney Yarımküre''dedir.', true),
('Spor', 'Bir futbol maçında ''hat-trick'' yapmak ne anlama gelir?', '["Tek maçta üç gol atmak", "Üç sarı kart görmek", "Üç asist yapmak", "Üç penaltı kurtarmak"]'::jsonb, 0, 'Hat-trick, bir oyuncunun aynı maçta üç gol atması demektir.', true),
('Günlük Hayat', 'Trafik ışıklarında ''dur'' anlamına gelen renk hangisidir?', '["Kırmızı", "Mavi", "Yeşil", "Sarı"]'::jsonb, 0, 'Kırmızı ışık durmayı, sarı hazırlanmayı, yeşil ise geçmeyi ifade eder.', true),
('Günlük Hayat', 'Gökkuşağında geleneksel olarak kaç renk sayılır?', '["8", "7", "6", "5"]'::jsonb, 1, 'Gökkuşağı geleneksel olarak 7 renkten oluşur (kırmızı, turuncu, sarı, yeşil, mavi, lacivert, mor).', true),
('Günlük Hayat', 'İngilizce''de ''hoşça kal'' anlamına gelen en yaygın ifade hangisidir?', '["Sorry", "Please", "Hello", "Goodbye"]'::jsonb, 3, 'Goodbye, İngilizce''de ''hoşça kal / güle güle'' anlamına gelir.', true),
('Günlük Hayat', 'Bir haftada kaç saat vardır?', '["144", "180", "168", "192"]'::jsonb, 2, '7 gün × 24 saat = 168 saattir.', true),
('Günlük Hayat', 'Mors alfabesinde ''SOS'' yardım çağrısı hangi sembollerle yazılır?', '["3 nokta, 3 çizgi, 3 nokta", "2 nokta, 2 çizgi, 2 nokta", "4 nokta, 2 çizgi", "3 çizgi, 3 nokta, 3 çizgi"]'::jsonb, 0, 'SOS sinyali Mors alfabesinde ''... --- ...'' (3 nokta, 3 çizgi, 3 nokta) şeklindedir.', true),
('Günlük Hayat', 'Japonya''nın para birimi hangisidir?', '["Yen", "Dolar", "Won", "Yuan"]'::jsonb, 0, 'Japonya''nın resmi para birimi Japon Yeni''dir.', true),
('Günlük Hayat', 'Avrupa Birliği''nin ortak para birimi olan Euro''nun simgesi hangisidir?', '["€", "£", "¥", "$"]'::jsonb, 0, 'Euro''nun uluslararası simgesi € işaretidir.', true),
('Günlük Hayat', 'Bir satranç oyununda iki tarafın başlangıçta toplam kaç taşı vardır?', '["16", "24", "32", "36"]'::jsonb, 2, 'Satrançta her oyuncunun 16 taşı vardır; toplamda 32 taşla başlanır.', true),
('Günlük Hayat', 'Dünyadaki en büyük sıcak olmayan (kutup) çölü hangisidir?', '["Antarktika", "Atacama Çölü", "Gobi Çölü", "Sahra Çölü"]'::jsonb, 0, 'Antarktika, çok düşük yağış miktarıyla dünyanın en büyük çölü kabul edilir.', true)
on conflict (question) do update set
  category = excluded.category,
  options = excluded.options,
  correct_index = excluded.correct_index,
  explanation = excluded.explanation,
  is_active = true;

-- Filter question selection to active questions only (preserving existing quiz_answers FKs).

create or replace function public.start_room(p_room_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_question_id uuid;
  v_asked jsonb := '[]'::jsonb;
  v_player record;
  v_player_ids uuid[];
  v_player_count integer;
  v_undercover_count integer;
  v_pair public.undercover_word_pairs%rowtype;
  v_index integer;
begin
  if v_user_id is null then raise exception 'authentication_required'; end if;
  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;
  if v_room.status <> 'waiting' then raise exception 'room_not_waiting'; end if;
  select count(*) into v_player_count from public.room_players where room_id = p_room_id;
  if v_player_count < 2 then raise exception 'need_two_players'; end if;
  if v_room.game_key = 'undercover' and v_player_count < 3 then raise exception 'need_three_players'; end if;
  if v_room.game_key = 'quick_quiz' then
    select id into v_question_id from public.quiz_questions where is_active = true order by random() limit 1;
    if v_question_id is null then raise exception 'quiz_questions_empty'; end if;
    v_asked := jsonb_build_array(v_question_id::text);
  elsif v_room.game_key = 'undercover' then
    select array_agg(user_id order by random()) into v_player_ids from public.room_players where room_id = p_room_id;
    v_undercover_count := case when v_player_count >= 12 then 3 when v_player_count >= 7 then 2 else 1 end;
    select * into v_pair from public.undercover_word_pairs order by random() limit 1;
    if v_pair.id is null then raise exception 'undercover_words_empty'; end if;
    delete from public.undercover_votes where room_id = p_room_id;
    delete from public.undercover_roles where room_id = p_room_id;
    for v_index in 1..array_length(v_player_ids, 1) loop
      insert into public.undercover_roles (room_id, user_id, role_key, secret_word)
      values (
        p_room_id,
        v_player_ids[v_index],
        case when v_index <= v_undercover_count then 'undercover' else 'civilian' end,
        case when v_index <= v_undercover_count then v_pair.undercover_word else v_pair.civilian_word end
      );
    end loop;
  end if;
  insert into public.game_sessions (room_id, game_key, state, current_round, started_at)
  values (
    p_room_id,
    v_room.game_key,
    case
      when v_room.game_key = 'quick_quiz' then jsonb_build_object(
        'question_id', v_question_id,
        'question_number', 1,
        'total_questions', 10,
        'duration_seconds', 15,
        'question_started_at', now(),
        'asked_ids', v_asked
      )
      when v_room.game_key = 'undercover' then jsonb_build_object(
        'phase', 'describing',
        'round', 1,
        'votes_received', 0,
        'category', v_pair.category
      )
      else '{}'::jsonb
    end,
    1,
    now()
  )
  on conflict (room_id) do update set
    game_key = excluded.game_key,
    state = excluded.state,
    current_round = excluded.current_round,
    started_at = excluded.started_at,
    updated_at = now();
  if v_room.game_key = 'quick_quiz' then
    for v_player in select user_id from public.room_players where room_id = p_room_id loop
      insert into public.quiz_scores (room_id, user_id, score)
      values (p_room_id, v_player.user_id, 0)
      on conflict (room_id, user_id) do update set score = 0, updated_at = now();
    end loop;
    delete from public.quiz_answers where room_id = p_room_id;
  end if;
  update public.rooms set status = 'playing' where id = p_room_id;
end;
$function$;

create or replace function public.advance_quiz_question(p_room_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_user_id uuid := auth.uid();
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
  v_question_id uuid;
  v_number integer;
  v_total integer;
  v_duration integer;
  v_started_at timestamptz;
  v_asked jsonb;
begin
  if v_user_id is null or not public.is_room_member(p_room_id) then raise exception 'room_membership_required'; end if;
  select * into v_room from public.rooms where id = p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if v_room.host_id <> v_user_id then raise exception 'host_only'; end if;
  select * into v_session from public.game_sessions where room_id = p_room_id and game_key = 'quick_quiz' for update;
  if not found then raise exception 'quiz_session_not_found'; end if;
  v_started_at := (v_session.state->>'question_started_at')::timestamptz;
  v_duration := coalesce((v_session.state->>'duration_seconds')::integer, 15);
  if now() < v_started_at + make_interval(secs => v_duration) then raise exception 'question_not_expired'; end if;
  v_number := coalesce((v_session.state->>'question_number')::integer, 1);
  v_total := coalesce((v_session.state->>'total_questions')::integer, 10);
  if v_number >= v_total then
    update public.rooms set status = 'finished' where id = p_room_id;
    update public.game_sessions set state = state || jsonb_build_object('phase', 'finished'), updated_at = now() where room_id = p_room_id;
    return jsonb_build_object('finished', true);
  end if;
  v_asked := coalesce(v_session.state->'asked_ids', '[]'::jsonb);
  select q.id into v_question_id from public.quiz_questions q where q.is_active = true and not (v_asked @> jsonb_build_array(q.id::text)) order by random() limit 1;
  if v_question_id is null then
    update public.rooms set status = 'finished' where id = p_room_id;
    update public.game_sessions set state = state || jsonb_build_object('phase', 'finished'), updated_at = now() where room_id = p_room_id;
    return jsonb_build_object('finished', true);
  end if;
  v_asked := v_asked || jsonb_build_array(v_question_id::text);
  update public.game_sessions set
    current_round = v_number + 1,
    state = jsonb_build_object(
      'question_id', v_question_id,
      'question_number', v_number + 1,
      'total_questions', v_total,
      'duration_seconds', v_duration,
      'question_started_at', now(),
      'asked_ids', v_asked
    ),
    updated_at = now()
  where room_id = p_room_id;
  return jsonb_build_object('finished', false, 'question_number', v_number + 1);
end;
$function$;

create or replace function public.advance_expired_quiz_questions()
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_room_id uuid;
  v_room public.rooms%rowtype;
  v_session public.game_sessions%rowtype;
  v_question_id uuid;
  v_number integer;
  v_total integer;
  v_duration integer;
  v_started_at timestamptz;
  v_asked jsonb;
  v_processed integer := 0;
begin
  -- Lock room before session, matching the manual host RPC lock order.
  for v_room_id in
    select gs.room_id
    from public.game_sessions gs
    join public.rooms r on r.id = gs.room_id
    where gs.game_key = 'quick_quiz'
      and r.status = 'playing'
      and gs.state->>'question_started_at' is not null
      and now() >= (gs.state->>'question_started_at')::timestamptz + make_interval(secs => coalesce((gs.state->>'duration_seconds')::integer, 15))
    order by (gs.state->>'question_started_at')::timestamptz
    limit 100
  loop
    select * into v_room from public.rooms where id = v_room_id for update skip locked;
    if not found then continue; end if;
    select * into v_session from public.game_sessions where room_id = v_room_id and game_key = 'quick_quiz' for update;
    if not found then continue; end if;
    v_started_at := (v_session.state->>'question_started_at')::timestamptz;
    v_duration := coalesce((v_session.state->>'duration_seconds')::integer, 15);
    if now() < v_started_at + make_interval(secs => v_duration) or v_room.status <> 'playing' then continue; end if;
    v_number := coalesce((v_session.state->>'question_number')::integer, 1);
    v_total := coalesce((v_session.state->>'total_questions')::integer, 10);
    if v_number >= v_total then
      update public.rooms set status = 'finished' where id = v_room_id;
      update public.game_sessions set state = state || jsonb_build_object('phase', 'finished'), updated_at = now() where room_id = v_room_id;
      v_processed := v_processed + 1;
      continue;
    end if;
    v_asked := coalesce(v_session.state->'asked_ids', '[]'::jsonb);
    select q.id into v_question_id from public.quiz_questions q where q.is_active = true and not (v_asked @> jsonb_build_array(q.id::text)) order by random() limit 1;
    if v_question_id is null then
      update public.rooms set status = 'finished' where id = v_room_id;
      update public.game_sessions set state = state || jsonb_build_object('phase', 'finished'), updated_at = now() where room_id = v_room_id;
      v_processed := v_processed + 1;
      continue;
    end if;
    v_asked := v_asked || jsonb_build_array(v_question_id::text);
    update public.game_sessions set
      current_round = v_number + 1,
      state = jsonb_build_object(
        'question_id', v_question_id,
        'question_number', v_number + 1,
        'total_questions', v_total,
        'duration_seconds', v_duration,
        'question_started_at', now(),
        'asked_ids', v_asked
      ),
      updated_at = now()
    where room_id = v_room_id;
    v_processed := v_processed + 1;
  end loop;
  return v_processed;
end;
$function$;