-- Replace overly difficult charades prompts with short, familiar, single-word prompts.
-- Existing 1,030 legacy prompts remain available as hard-level content but are no longer picked by SAKU.
update public.charades_deck set difficulty='hard';

insert into public.charades_deck
  (category,target_word,forbidden_words,difficulty,source_key)
values
('Hayvan','Kedi',array['miyav','fare','evcil' ]::text[],'easy','saku_easy_v1_001'),
('Hayvan','Köpek',array['havlamak','kemik','evcil' ]::text[],'easy','saku_easy_v1_002'),
('Hayvan','İnek',array['süt','mö','çiftlik' ]::text[],'easy','saku_easy_v1_003'),
('Hayvan','At',array['nal','binmek','koşmak' ]::text[],'easy','saku_easy_v1_004'),
('Hayvan','Koyun',array['yün','melemek','sürü' ]::text[],'easy','saku_easy_v1_005'),
('Hayvan','Keçi',array['boynuz','süt','dağ' ]::text[],'easy','saku_easy_v1_006'),
('Hayvan','Tavuk',array['yumurta','gıdak','kümes' ]::text[],'easy','saku_easy_v1_007'),
('Hayvan','Horoz',array['ötmek','sabah','ibik' ]::text[],'easy','saku_easy_v1_008'),
('Hayvan','Ördek',array['vakvak','göl','su' ]::text[],'easy','saku_easy_v1_009'),
('Hayvan','Balık',array['yüzmek','akvaryum','deniz' ]::text[],'easy','saku_easy_v1_010'),
('Hayvan','Kuş',array['kanat','uçmak','yuva' ]::text[],'easy','saku_easy_v1_011'),
('Hayvan','Arı',array['bal','vızıldamak','kovan' ]::text[],'easy','saku_easy_v1_012'),
('Hayvan','Kelebek',array['kanat','renkli','çiçek' ]::text[],'easy','saku_easy_v1_013'),
('Hayvan','Tavşan',array['havuç','kulak','zıplamak' ]::text[],'easy','saku_easy_v1_014'),
('Hayvan','Fare',array['peynir','kuyruk','küçük' ]::text[],'easy','saku_easy_v1_015'),
('Hayvan','Aslan',array['kükremek','yelesi','kral' ]::text[],'easy','saku_easy_v1_016'),
('Hayvan','Fil',array['hortum','büyük','kulak' ]::text[],'easy','saku_easy_v1_017'),
('Hayvan','Maymun',array['muz','ağaç','tırmanmak' ]::text[],'easy','saku_easy_v1_018'),
('Hayvan','Ayı',array['bal','orman','kış' ]::text[],'easy','saku_easy_v1_019'),
('Hayvan','Yılan',array['sürünmek','zehir','uzun' ]::text[],'easy','saku_easy_v1_020'),
('Hayvan','Kurbağa',array['vırak','zıplamak','göl' ]::text[],'easy','saku_easy_v1_021'),
('Hayvan','Kaplumbağa',array['kabuk','yavaş','taşımak' ]::text[],'easy','saku_easy_v1_022'),
('Hayvan','Penguen',array['buz','kaymak','siyah' ]::text[],'easy','saku_easy_v1_023'),
('Hayvan','Zürafa',array['boyun','uzun','benek' ]::text[],'easy','saku_easy_v1_024'),
('Hayvan','Maymun',array['muz','dal','zıplamak' ]::text[],'easy','saku_easy_v1_025'),
('Meyve','Elma',array['kırmızı','meyve','ısırmak' ]::text[],'easy','saku_easy_v1_026'),
('Meyve','Armut',array['yeşil','meyve','sulu' ]::text[],'easy','saku_easy_v1_027'),
('Meyve','Muz',array['sarı','kabuk','maymun' ]::text[],'easy','saku_easy_v1_028'),
('Meyve','Portakal',array['turuncu','sıkmak','meyve' ]::text[],'easy','saku_easy_v1_029'),
('Meyve','Çilek',array['kırmızı','küçük','tatlı' ]::text[],'easy','saku_easy_v1_030'),
('Meyve','Kiraz',array['sap','kırmızı','meyve' ]::text[],'easy','saku_easy_v1_031'),
('Meyve','Üzüm',array['salkım','asma','meyve' ]::text[],'easy','saku_easy_v1_032'),
('Meyve','Limon',array['ekşi','sarı','çay' ]::text[],'easy','saku_easy_v1_033'),
('Meyve','Şeftali',array['tüylü','çekirdek','meyve' ]::text[],'easy','saku_easy_v1_034'),
('Meyve','Karpuz',array['dilim','çekirdek','yaz' ]::text[],'easy','saku_easy_v1_035'),
('Meyve','Kavun',array['dilim','koku','yaz' ]::text[],'easy','saku_easy_v1_036'),
('Sebze','Domates',array['kırmızı','salata','sos' ]::text[],'easy','saku_easy_v1_037'),
('Sebze','Salatalık',array['yeşil','cacık','kabuk' ]::text[],'easy','saku_easy_v1_038'),
('Sebze','Patates',array['kızartma','püre','kumpir' ]::text[],'easy','saku_easy_v1_039'),
('Sebze','Soğan',array['ağlamak','doğramak','koku' ]::text[],'easy','saku_easy_v1_040'),
('Sebze','Havuç',array['turuncu','tavşan','göz' ]::text[],'easy','saku_easy_v1_041'),
('Sebze','Biber',array['dolma','acı','yeşil' ]::text[],'easy','saku_easy_v1_042'),
('Sebze','Marul',array['salata','yeşil','yaprak' ]::text[],'easy','saku_easy_v1_043'),
('Sebze','Mısır',array['patlamış','koçan','sarı' ]::text[],'easy','saku_easy_v1_044'),
('Sebze','Sarımsak',array['koku','diş','yemek' ]::text[],'easy','saku_easy_v1_045'),
('Yiyecek','Ekmek',array['fırın','dilim','un' ]::text[],'easy','saku_easy_v1_046'),
('Yiyecek','Peynir',array['süt','kahvaltı','kaşar' ]::text[],'easy','saku_easy_v1_047'),
('Yiyecek','Yumurta',array['tavuk','kırmak','haşlamak' ]::text[],'easy','saku_easy_v1_048'),
('Yiyecek','Simit',array['susam','çay','halka' ]::text[],'easy','saku_easy_v1_049'),
('Yiyecek','Pizza',array['dilim','peynir','fırın' ]::text[],'easy','saku_easy_v1_050'),
('Yiyecek','Hamburger',array['ekmek','köfte','ketçap' ]::text[],'easy','saku_easy_v1_051'),
('Yiyecek','Dondurma',array['soğuk','külah','yaz' ]::text[],'easy','saku_easy_v1_052'),
('Yiyecek','Çorba',array['kaşık','sıcak','kase' ]::text[],'easy','saku_easy_v1_053'),
('Yiyecek','Pilav',array['pirinç','tane','tereyağı' ]::text[],'easy','saku_easy_v1_054'),
('Yiyecek','Makarna',array['spagetti','sos','tabak' ]::text[],'easy','saku_easy_v1_055'),
('Yiyecek','Köfte',array['ızgara','yuvarlak','et' ]::text[],'easy','saku_easy_v1_056'),
('Yiyecek','Patates',array['kızartma','ketçap','kumpir' ]::text[],'easy','saku_easy_v1_057'),
('Yiyecek','Bal',array['arı','tatlı','kaşık' ]::text[],'easy','saku_easy_v1_058'),
('Yiyecek','Reçel',array['kavanoz','meyve','kahvaltı' ]::text[],'easy','saku_easy_v1_059'),
('Yiyecek','Çikolata',array['tatlı','kakao','paket' ]::text[],'easy','saku_easy_v1_060'),
('Ev Eşyası','Masa',array['sandalye','üstünde','tahta' ]::text[],'easy','saku_easy_v1_061'),
('Ev Eşyası','Sandalye',array['oturmak','masa','ayak' ]::text[],'easy','saku_easy_v1_062'),
('Ev Eşyası','Koltuk',array['oturmak','salon','yumuşak' ]::text[],'easy','saku_easy_v1_063'),
('Ev Eşyası','Yatak',array['uyumak','yorgan','oda' ]::text[],'easy','saku_easy_v1_064'),
('Ev Eşyası','Yastık',array['baş','uyumak','yumuşak' ]::text[],'easy','saku_easy_v1_065'),
('Ev Eşyası','Battaniye',array['örtünmek','sıcak','koltuk' ]::text[],'easy','saku_easy_v1_066'),
('Ev Eşyası','Kapı',array['açmak','kilit','kol' ]::text[],'easy','saku_easy_v1_067'),
('Ev Eşyası','Pencere',array['cam','perde','açmak' ]::text[],'easy','saku_easy_v1_068'),
('Ev Eşyası','Perde',array['pencere','kumaş','çekmek' ]::text[],'easy','saku_easy_v1_069'),
('Ev Eşyası','Halı',array['yer','süpürmek','desen' ]::text[],'easy','saku_easy_v1_070'),
('Ev Eşyası','Lamba',array['ışık','ampul','masa' ]::text[],'easy','saku_easy_v1_071'),
('Ev Eşyası','Ayna',array['yansıma','bakmak','cam' ]::text[],'easy','saku_easy_v1_072'),
('Ev Eşyası','Saat',array['zaman','kol','tik' ]::text[],'easy','saku_easy_v1_073'),
('Ev Eşyası','Telefon',array['aramak','konuşmak','cep' ]::text[],'easy','saku_easy_v1_074'),
('Ev Eşyası','Televizyon',array['kumanda','kanal','ekran' ]::text[],'easy','saku_easy_v1_075'),
('Ev Eşyası','Kumanda',array['televizyon','tuş','kanal' ]::text[],'easy','saku_easy_v1_076'),
('Ev Eşyası','Bardak',array['su','cam','içmek' ]::text[],'easy','saku_easy_v1_077'),
('Ev Eşyası','Tabak',array['yemek','çatal','masa' ]::text[],'easy','saku_easy_v1_078'),
('Ev Eşyası','Kaşık',array['çorba','yemek','metal' ]::text[],'easy','saku_easy_v1_079'),
('Ev Eşyası','Çatal',array['yemek','diş','kaşık' ]::text[],'easy','saku_easy_v1_080'),
('Ev Eşyası','Bıçak',array['kesmek','mutfak','keskin' ]::text[],'easy','saku_easy_v1_081'),
('Ev Eşyası','Tencere',array['yemek','kapak','ocak' ]::text[],'easy','saku_easy_v1_082'),
('Ev Eşyası','Tava',array['kızartmak','yumurta','ocak' ]::text[],'easy','saku_easy_v1_083'),
('Ev Eşyası','Süpürge',array['temizlik','toz','yer' ]::text[],'easy','saku_easy_v1_084'),
('Ev Eşyası','Ütü',array['kıyafet','kırışık','buhar' ]::text[],'easy','saku_easy_v1_085'),
('Ev Eşyası','Sabun',array['el','köpük','yıkamak' ]::text[],'easy','saku_easy_v1_086'),
('Ev Eşyası','Havlu',array['banyo','kurulanmak','ıslak' ]::text[],'easy','saku_easy_v1_087'),
('Ev Eşyası','Tarak',array['saç','diş','taralmak' ]::text[],'easy','saku_easy_v1_088'),
('Ev Eşyası','Fırça',array['diş','boya','temizlik' ]::text[],'easy','saku_easy_v1_089'),
('Ev Eşyası','Anahtar',array['kapı','kilit','açmak' ]::text[],'easy','saku_easy_v1_090'),
('Ev Eşyası','Şemsiye',array['yağmur','ıslanmak','sap' ]::text[],'easy','saku_easy_v1_091'),
('Ev Eşyası','Valiz',array['seyahat','tekerlek','tatil' ]::text[],'easy','saku_easy_v1_092'),
('Kıyafet','Ayakkabı',array['ayak','bağcık','giymek' ]::text[],'easy','saku_easy_v1_093'),
('Kıyafet','Çorap',array['ayak','eş','giymek' ]::text[],'easy','saku_easy_v1_094'),
('Kıyafet','Gömlek',array['düğme','yaka','giymek' ]::text[],'easy','saku_easy_v1_095'),
('Kıyafet','Pantolon',array['bacak','kemer','giymek' ]::text[],'easy','saku_easy_v1_096'),
('Kıyafet','Elbise',array['kadın','etek','giymek' ]::text[],'easy','saku_easy_v1_097'),
('Kıyafet','Etek',array['bel','kadın','giymek' ]::text[],'easy','saku_easy_v1_098'),
('Kıyafet','Şapka',array['baş','güneş','takmak' ]::text[],'easy','saku_easy_v1_099'),
('Kıyafet','Mont',array['kış','soğuk','fermuar' ]::text[],'easy','saku_easy_v1_100'),
('Kıyafet','Atkı',array['boyun','kış','örgü' ]::text[],'easy','saku_easy_v1_101'),
('Kıyafet','Eldiven',array['el','kış','parmak' ]::text[],'easy','saku_easy_v1_102'),
('Kıyafet','Kemer',array['bel','pantolon','delik' ]::text[],'easy','saku_easy_v1_103'),
('Kıyafet','Kravat',array['boyun','takım','düğüm' ]::text[],'easy','saku_easy_v1_104'),
('Kıyafet','Gözlük',array['göz','cam','takmak' ]::text[],'easy','saku_easy_v1_105'),
('Kıyafet','Terlik',array['ayak','ev','rahat' ]::text[],'easy','saku_easy_v1_106'),
('Vücut','Göz',array['görmek','kirpik','bakmak' ]::text[],'easy','saku_easy_v1_107'),
('Vücut','Kulak',array['duymak','ses','işitmek' ]::text[],'easy','saku_easy_v1_108'),
('Vücut','Burun',array['koku','nefes','yüz' ]::text[],'easy','saku_easy_v1_109'),
('Vücut','Ağız',array['konuşmak','dudak','yemek' ]::text[],'easy','saku_easy_v1_110'),
('Vücut','Diş',array['fırçalamak','ağız','beyaz' ]::text[],'easy','saku_easy_v1_111'),
('Vücut','Dil',array['tatmak','ağız','konuşmak' ]::text[],'easy','saku_easy_v1_112'),
('Vücut','Saç',array['baş','tarak','kesmek' ]::text[],'easy','saku_easy_v1_113'),
('Vücut','El',array['parmak','tutmak','beş' ]::text[],'easy','saku_easy_v1_114'),
('Vücut','Kol',array['omuz','dirsek','vücut' ]::text[],'easy','saku_easy_v1_115'),
('Vücut','Bacak',array['diz','yürümek','ayak' ]::text[],'easy','saku_easy_v1_116'),
('Vücut','Ayak',array['yürümek','ayakkabı','parmak' ]::text[],'easy','saku_easy_v1_117'),
('Vücut','Parmak',array['el','tırnak','beş' ]::text[],'easy','saku_easy_v1_118'),
('Vücut','Diz',array['bacak','çökmek','kapak' ]::text[],'easy','saku_easy_v1_119'),
('Vücut','Karın',array['mide','açlık','göbek' ]::text[],'easy','saku_easy_v1_120'),
('Vücut','Sırt',array['arka','kaşımak','omurga' ]::text[],'easy','saku_easy_v1_121'),
('Vücut','Omuz',array['kol','çanta','boyun' ]::text[],'easy','saku_easy_v1_122'),
('Vücut','Kaş',array['göz','yüz','alın' ]::text[],'easy','saku_easy_v1_123'),
('Meslek','Doktor',array['hastane','ilaç','muayene' ]::text[],'easy','saku_easy_v1_124'),
('Meslek','Öğretmen',array['okul','ders','tahta' ]::text[],'easy','saku_easy_v1_125'),
('Meslek','Polis',array['üniforma','suçlu','karakol' ]::text[],'easy','saku_easy_v1_126'),
('Meslek','Asker',array['üniforma','ordu','kışla' ]::text[],'easy','saku_easy_v1_127'),
('Meslek','Şoför',array['araba','direksiyon','sürmek' ]::text[],'easy','saku_easy_v1_128'),
('Meslek','Aşçı',array['mutfak','yemek','şapka' ]::text[],'easy','saku_easy_v1_129'),
('Meslek','Berber',array['saç','makas','tıraş' ]::text[],'easy','saku_easy_v1_130'),
('Meslek','Kasap',array['et','bıçak','dükkan' ]::text[],'easy','saku_easy_v1_131'),
('Meslek','Pilot',array['uçak','kokpit','uçmak' ]::text[],'easy','saku_easy_v1_132'),
('Meslek','Çiftçi',array['tarla','traktör','ekin' ]::text[],'easy','saku_easy_v1_133'),
('Meslek','Ressam',array['boya','fırça','tuval' ]::text[],'easy','saku_easy_v1_134'),
('Meslek','Şarkıcı',array['mikrofon','şarkı','sahne' ]::text[],'easy','saku_easy_v1_135'),
('Meslek','Dansçı',array['müzik','dans','sahne' ]::text[],'easy','saku_easy_v1_136'),
('Meslek','Futbolcu',array['top','gol','saha' ]::text[],'easy','saku_easy_v1_137'),
('Meslek','İtfaiyeci',array['yangın','hortum','su' ]::text[],'easy','saku_easy_v1_138'),
('Meslek','Hemşire',array['hastane','iğne','doktor' ]::text[],'easy','saku_easy_v1_139'),
('Meslek','Garson',array['lokanta','sipariş','tepsi' ]::text[],'easy','saku_easy_v1_140'),
('Meslek','Postacı',array['mektup','zarf','kapı' ]::text[],'easy','saku_easy_v1_141'),
('Ulaşım','Araba',array['tekerlek','direksiyon','yol' ]::text[],'easy','saku_easy_v1_142'),
('Ulaşım','Otobüs',array['durak','yolcu','şoför' ]::text[],'easy','saku_easy_v1_143'),
('Ulaşım','Tren',array['ray','vagon','istasyon' ]::text[],'easy','saku_easy_v1_144'),
('Ulaşım','Uçak',array['kanat','pilot','hava' ]::text[],'easy','saku_easy_v1_145'),
('Ulaşım','Gemi',array['deniz','kaptan','liman' ]::text[],'easy','saku_easy_v1_146'),
('Ulaşım','Bisiklet',array['pedal','tekerlek','zincir' ]::text[],'easy','saku_easy_v1_147'),
('Ulaşım','Motosiklet',array['kask','motor','iki' ]::text[],'easy','saku_easy_v1_148'),
('Ulaşım','Taksi',array['sarı','şoför','ücret' ]::text[],'easy','saku_easy_v1_149'),
('Ulaşım','Kamyon',array['yük','kasa','şoför' ]::text[],'easy','saku_easy_v1_150'),
('Ulaşım','Traktör',array['tarla','çiftçi','tekerlek' ]::text[],'easy','saku_easy_v1_151'),
('Ulaşım','Helikopter',array['pervane','uçmak','pilot' ]::text[],'easy','saku_easy_v1_152'),
('Ulaşım','Metro',array['yeraltı','istasyon','ray' ]::text[],'easy','saku_easy_v1_153'),
('Ulaşım','Vapur',array['deniz','martı','iskele' ]::text[],'easy','saku_easy_v1_154'),
('Ulaşım','Ambulans',array['hasta','hastane','siren' ]::text[],'easy','saku_easy_v1_155'),
('Doğa','Güneş',array['sarı','gündüz','sıcak' ]::text[],'easy','saku_easy_v1_156'),
('Doğa','Ay',array['gece','gökyüzü','hilal' ]::text[],'easy','saku_easy_v1_157'),
('Doğa','Yıldız',array['gece','parlamak','gökyüzü' ]::text[],'easy','saku_easy_v1_158'),
('Doğa','Bulut',array['gökyüzü','beyaz','yağmur' ]::text[],'easy','saku_easy_v1_159'),
('Doğa','Yağmur',array['şemsiye','ıslanmak','damla' ]::text[],'easy','saku_easy_v1_160'),
('Doğa','Kar',array['beyaz','kış','soğuk' ]::text[],'easy','saku_easy_v1_161'),
('Doğa','Rüzgar',array['esmek','uçurmak','hava' ]::text[],'easy','saku_easy_v1_162'),
('Doğa','Ağaç',array['dal','yaprak','orman' ]::text[],'easy','saku_easy_v1_163'),
('Doğa','Çiçek',array['koku','yaprak','vazo' ]::text[],'easy','saku_easy_v1_164'),
('Doğa','Yaprak',array['ağaç','yeşil','dal' ]::text[],'easy','saku_easy_v1_165'),
('Doğa','Deniz',array['dalga','yüzmek','mavi' ]::text[],'easy','saku_easy_v1_166'),
('Doğa','Dağ',array['tepe','tırmanmak','yüksek' ]::text[],'easy','saku_easy_v1_167'),
('Doğa','Orman',array['ağaç','yeşil','hayvan' ]::text[],'easy','saku_easy_v1_168'),
('Doğa','Nehir',array['su','akmak','köprü' ]::text[],'easy','saku_easy_v1_169'),
('Doğa','Taş',array['sert','yol','küçük' ]::text[],'easy','saku_easy_v1_170'),
('Doğa','Kum',array['sahil','plaj','ince' ]::text[],'easy','saku_easy_v1_171'),
('Doğa','Ateş',array['yanmak','duman','sıcak' ]::text[],'easy','saku_easy_v1_172'),
('Doğa','Buz',array['soğuk','erimek','su' ]::text[],'easy','saku_easy_v1_173'),
('Doğa','Gölge',array['ışık','karanlık','güneş' ]::text[],'easy','saku_easy_v1_174'),
('Doğa','Gökkuşağı',array['renk','yağmur','gökyüzü' ]::text[],'easy','saku_easy_v1_175'),
('Okul','Kitap',array['okumak','sayfa','kapak' ]::text[],'easy','saku_easy_v1_176'),
('Okul','Defter',array['yazmak','sayfa','kalem' ]::text[],'easy','saku_easy_v1_177'),
('Okul','Kalem',array['yazmak','uç','defter' ]::text[],'easy','saku_easy_v1_178'),
('Okul','Silgi',array['yanlış','kalem','silmek' ]::text[],'easy','saku_easy_v1_179'),
('Okul','Cetvel',array['ölçmek','çizgi','santim' ]::text[],'easy','saku_easy_v1_180'),
('Okul','Makas',array['kesmek','kağıt','iki' ]::text[],'easy','saku_easy_v1_181'),
('Okul','Çanta',array['taşımak','okul','sırt' ]::text[],'easy','saku_easy_v1_182'),
('Okul','Tahta',array['öğretmen','tebeşir','sınıf' ]::text[],'easy','saku_easy_v1_183'),
('Okul','Sıra',array['öğrenci','oturmak','masa' ]::text[],'easy','saku_easy_v1_184'),
('Okul','Zil',array['çaldı','ders','okul' ]::text[],'easy','saku_easy_v1_185'),
('Spor','Futbol',array['top','gol','kale' ]::text[],'easy','saku_easy_v1_186'),
('Spor','Basketbol',array['pota','top','smaç' ]::text[],'easy','saku_easy_v1_187'),
('Spor','Voleybol',array['file','top','takım' ]::text[],'easy','saku_easy_v1_188'),
('Spor','Tenis',array['raket','top','file' ]::text[],'easy','saku_easy_v1_189'),
('Spor','Yüzme',array['havuz','su','kulvar' ]::text[],'easy','saku_easy_v1_190'),
('Spor','Koşu',array['hızlı','ayak','yarış' ]::text[],'easy','saku_easy_v1_191'),
('Spor','Güreş',array['minder','yağ','rakip' ]::text[],'easy','saku_easy_v1_192'),
('Spor','Boks',array['eldiven','ring','yumruk' ]::text[],'easy','saku_easy_v1_193'),
('Spor','Kayak',array['kar','dağ','kış' ]::text[],'easy','saku_easy_v1_194'),
('Spor','Paten',array['tekerlek','buz','kaymak' ]::text[],'easy','saku_easy_v1_195'),
('Spor','Bowling',array['labut','top','salon' ]::text[],'easy','saku_easy_v1_196'),
('Spor','Bisiklet',array['pedal','tekerlek','yarış' ]::text[],'easy','saku_easy_v1_197'),
('Spor','Golf',array['sopa','delik','top' ]::text[],'easy','saku_easy_v1_198'),
('Oyuncak','Top',array['yuvarlak','atmak','oyun' ]::text[],'easy','saku_easy_v1_199'),
('Oyuncak','Balon',array['şişirmek','uçmak','parti' ]::text[],'easy','saku_easy_v1_200'),
('Oyuncak','Bebek',array['oyuncak','kız','kundak' ]::text[],'easy','saku_easy_v1_201'),
('Oyuncak','Uçurtma',array['rüzgar','ip','gökyüzü' ]::text[],'easy','saku_easy_v1_202'),
('Oyuncak','Araba',array['oyuncak','tekerlek','sürmek' ]::text[],'easy','saku_easy_v1_203'),
('Oyuncak','Lego',array['parça','yapmak','renkli' ]::text[],'easy','saku_easy_v1_204'),
('Müzik','Gitar',array['tel','çalmak','müzik' ]::text[],'easy','saku_easy_v1_205'),
('Müzik','Davul',array['vurmak','ritim','tokmak' ]::text[],'easy','saku_easy_v1_206'),
('Müzik','Piyano',array['tuş','çalmak','müzik' ]::text[],'easy','saku_easy_v1_207'),
('Müzik','Flüt',array['üflemek','ses','delik' ]::text[],'easy','saku_easy_v1_208'),
('Müzik','Mikrofon',array['şarkı','ses','sahne' ]::text[],'easy','saku_easy_v1_209')
on conflict (category,target_word) do update
set forbidden_words=excluded.forbidden_words,
    difficulty='easy',
    source_key=excluded.source_key;

-- Existing and future games use only the curated easy pool.
update public.game_sessions
set state=jsonb_set(state,'{difficulty}','"easy"'::jsonb,true),
    updated_at=now()
where game_key='charades' and state->>'phase'='playing';

create or replace function public.start_charades_game(p_room_id uuid, p_difficulty text default 'easy')
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.rooms%rowtype;
  ids uuid[];
  n integer;
  first_id uuid;
  c public.charades_deck%rowtype;
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;
  select * into r from public.rooms where id=p_room_id for update;
  if not found then raise exception 'room_not_found'; end if;
  if r.host_id<>auth.uid() then raise exception 'host_only'; end if;
  if r.game_key<>'charades' then raise exception 'wrong_game'; end if;
  if r.status<>'waiting' then raise exception 'room_not_waiting'; end if;

  select array_agg(user_id order by joined_at),count(*)
    into ids,n from public.room_players where room_id=p_room_id;
  if n<2 then raise exception 'need_two_players'; end if;

  -- Always use the easy, single-word pool. Ignore older clients that still send "mixed".
  select * into c from public.charades_deck
  where difficulty='easy'
  order by random() limit 1;
  if c.id is null then raise exception 'charades_easy_deck_empty'; end if;

  first_id:=ids[1];
  delete from public.charades_private_cards where room_id=p_room_id;
  delete from public.charades_scores where room_id=p_room_id;
  insert into public.charades_scores(room_id,team,score) values(p_room_id,1,0),(p_room_id,2,0);
  insert into public.charades_private_cards(room_id,user_id,target_word,forbidden_words,category)
  values(p_room_id,first_id,c.target_word,c.forbidden_words,c.category);

  insert into public.game_sessions(room_id,game_key,state,current_round,started_at)
  values(
    p_room_id,'charades',
    jsonb_build_object(
      'player_order',to_jsonb(ids),
      'turn_index',0,
      'current_player_id',first_id,
      'current_team',1,
      'turn_seconds',60,
      'turn_started_at',now(),
      'turn_ends_at',now()+interval '60 seconds',
      'round_number',1,
      'turn_count',0,
      'max_turns',n*2,
      'phase','playing',
      'correct_count',0,
      'difficulty','easy',
      'used_card_ids',jsonb_build_array(c.id)
    ),
    1,now()
  )
  on conflict(room_id) do update
    set game_key='charades',state=excluded.state,current_round=1,
        started_at=now(),updated_at=now();
  update public.rooms set status='playing' where id=p_room_id;
end;
$$;

revoke all on function public.start_charades_game(uuid,text) from public,anon;
grant execute on function public.start_charades_game(uuid,text) to authenticated;
