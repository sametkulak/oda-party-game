// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'package:flutter/material.dart';
import '../services/oda_backend.dart';
import '../services/room_session_store.dart';

class NargileRaceScreen extends StatefulWidget {
  const NargileRaceScreen({super.key, required this.roomId});
  final String roomId;
  @override
  State<NargileRaceScreen> createState() => _NargileRaceScreenState();
}

class _Challenge {
  final String title, brief, question, answer, explanation;
  final IconData icon;
  final List<String> options;
  const _Challenge(this.title,this.brief,this.question,this.answer,this.explanation,this.icon,this.options);
}

class _NargileRaceScreenState extends State<NargileRaceScreen> {
  static const challenges = <_Challenge>[
    _Challenge('Parçayı tanı','Atölye masasındaki parçaları incele.','Cam tabana bağlanan uzun ana parça hangisi?','Gövde','Gövde, tabanla diğer üst parçalar arasındaki ana bağlantıdır.',Icons.vertical_align_bottom_rounded,['Gövde','Tepsi','Hortum','Maşa']),
    _Challenge('Seviye kontrolü','Görsel kontrol istasyonundasın.','Kontrol listesinde hangi durum işaretlenmeli?','Üretici işaretli güvenli seviye','Sıvı seviyesi yalnızca ürünün üretici talimatındaki işaretlere göre kontrol edilir.',Icons.water_drop_rounded,['Tabanı ağzına kadar doldur','Üretici işaretli güvenli seviye','Hiç kontrol etme','Rastgele bir seviye seç']),
    _Challenge('Tepsi eşleştirme','Doğru parçayı seçip yerine yerleştir.','Gövdenin üst bölümünde duran yuvarlak parça hangisi?','Tepsi','Tepsi, gövdenin üst bölümünde konumlanan parçadır.',Icons.circle_outlined,['Cam taban','Tepsi','Hortum','Conta']),
    _Challenge('Başlık istasyonu','Parçaları şekillerinden ayırt et.','Üstte hazne biçiminde bulunan parça hangisi?','Başlık','Başlık, ekipmanın üst bölümündeki hazne parçasıdır.',Icons.restaurant_menu_rounded,['Başlık','Gövde','Tepsi','Valf']),
    _Challenge('Bağlantı kontrolü','Bağlantı parçalarını doğru eşleştir.','Hortum bağlantısında sızdırmazlığa yardımcı olan küçük parça hangisi?','Conta','Conta, bağlantı yüzeyleri arasında sızdırmazlık sağlar. Hasarlı parçalar kullanılmamalıdır.',Icons.cable_rounded,['Tepsi','Conta','Cam taban','Kömürlük']),
    _Challenge('Usta kontrolü','Son kontrol listesini tamamla.','Temiz ve güvenli ekipman kontrolünde hangisi doğru yaklaşımdır?','Parçaları kontrol edip hasarlı olanı kullanmamak','Temizlik, sağlamlık ve üretici talimatlarına uygunluk son kontrolün temelidir.',Icons.verified_rounded,['Hasarlı parçayı kullanmaya devam et','Parçaları kontrol edip hasarlı olanı kullanmamak','Temizliği atlamak','Bağlantıları kontrol etmemek'],),
  ];

  Timer? _poll;
  Map<String,dynamic>? _state;
  bool _busy=false;
  String? _error;
  String? _selected;
  String? _feedback;
  bool _answered=false;

  @override
  void initState(){super.initState();_load();_poll=Timer.periodic(const Duration(seconds:2),(_)=>_load());}
  @override
  void dispose(){_poll?.cancel();super.dispose();}

  Future<void> _load() async {
    if(_busy)return;
    try {
      final v=await OdaBackend.fetchNargileRaceState(widget.roomId);
      if(!mounted)return;
      final players=List<Map<String,dynamic>>.from(v['players'] as List? ?? const []);
      final me=v['my_user_id'];
      final mine=players.firstWhere((p)=>p['user_id']==me,orElse:()=>{});
      final next=(mine['step_index'] as int?)??0;
      setState(()=>_state=v);
      if(next<challenges.length && _answered && _selected==null) setState(()=>_answered=false);
    } catch(e){if(mounted)setState(()=>_error='Yarışma bilgisi alınamadı.');}
  }

  Future<void> _choose(String option,int index) async {
    if(_busy||_answered)return;
    final challenge=challenges[index];
    setState(()=>_selected=option);
    if(option!=challenge.answer){
      setState(()=>_feedback='Bu parça değil. İpucunu tekrar oku ve başka bir seçim yap.');
      return;
    }
    setState(()=>_feedback='Doğru eşleşme! +100 puan');
    await Future.delayed(const Duration(milliseconds:650));
    if(!mounted)return;
    setState(()=>_busy=true);
    try{
      await OdaBackend.submitNargileRaceStep(widget.roomId,index);
      if(mounted)setState(()=>_answered=true);
      await _load();
      if(mounted)setState(()=>_selected=null);
    }catch(e){
      if(mounted)setState(()=>_feedback='Adım kaydedilemedi. Tekrar dene.');
    }finally{if(mounted)setState(()=>_busy=false);}
  }

  @override
  Widget build(BuildContext context){
    final players=List<Map<String,dynamic>>.from(_state?['players'] as List? ?? const []);
    final me=_state?['my_user_id'];
    final mine=players.firstWhere((p)=>p['user_id']==me,orElse:()=>{});
    final index=(mine['step_index'] as int?)??0;
    final done=index>=challenges.length;
    final challenge=challenges[done?challenges.length-1:index];
    final sorted=[...players]..sort((a,b){
      final progress=(b['step_index'] as int? ?? 0).compareTo(a['step_index'] as int? ?? 0);
      return progress!=0?progress:(b['score'] as int? ?? 0).compareTo(a['score'] as int? ?? 0);
    });
    return Scaffold(
      appBar:AppBar(title:const Text('🫧 Nargile Atölyesi • Yarış')),
      body:_state==null?Center(child:_error!=null?Text(_error!):const CircularProgressIndicator()):ListView(
        padding:const EdgeInsets.all(16),
        children:[
          Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(gradient:const LinearGradient(colors:[Color(0xFF392B60),Color(0xFF201B35)]),borderRadius:BorderRadius.circular(22)),
            child:Column(children:[
              Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[const Text('USTALIK PARKURU',style:TextStyle(letterSpacing:1.4,fontWeight:FontWeight.bold,color:Color(0xFFD5C7FF))),Text('${mine['score']??0} PUAN',style:const TextStyle(fontWeight:FontWeight.bold,color:Color(0xFFFFD477)))]),
              const SizedBox(height:14),
              Row(children:List.generate(challenges.length,(i)=>Expanded(child:Container(height:7,margin:const EdgeInsets.symmetric(horizontal:2),decoration:BoxDecoration(color:i<index?const Color(0xFF8DE0B2):Colors.white24,borderRadius:BorderRadius.circular(8)))))),
              const SizedBox(height:8),
              Text(done?'Parkur tamamlandı!':'İstasyon ${index+1} / ${challenges.length}',style:const TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
              const Text('Rakiplerinden önce doğru eşleşmeleri yap.',style:TextStyle(color:Colors.white70)),
            ])),
          const SizedBox(height:16),
          if(!done) Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(color:const Color(0xFF211D38),borderRadius:BorderRadius.circular(22),border:Border.all(color:const Color(0xFF8066D9))),
            child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              Row(children:[Icon(challenge.icon,size:32,color:const Color(0xFFBDA9FF)),const SizedBox(width:10),Expanded(child:Text(challenge.title,style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold)))]),
              const SizedBox(height:8),
              Text(challenge.brief,style:const TextStyle(color:Colors.white60)),
              const SizedBox(height:18),
              Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:Colors.black26,borderRadius:BorderRadius.circular(16)),child:Column(children:[
                const Text('GÖREV',style:TextStyle(fontSize:11,letterSpacing:2,color:Color(0xFFBDA9FF),fontWeight:FontWeight.bold)),
                const SizedBox(height:8),
                Text(challenge.question,textAlign:TextAlign.center,style:const TextStyle(fontSize:18,fontWeight:FontWeight.w600)),
              ])),
              const SizedBox(height:16),
              ...challenge.options.map((option){
                final selected=_selected==option;
                final correct=option==challenge.answer;
                final showCorrect=_feedback?.startsWith('Doğru')==true && correct;
                return Padding(padding:const EdgeInsets.only(bottom:9),child:InkWell(
                  borderRadius:BorderRadius.circular(14),
                  onTap:()=>_choose(option,index),
                  child:AnimatedContainer(duration:const Duration(milliseconds:180),padding:const EdgeInsets.symmetric(horizontal:14,vertical:15),decoration:BoxDecoration(
                    color:showCorrect?const Color(0xFF174936):selected?const Color(0xFF51406F):const Color(0xFF302A45),
                    borderRadius:BorderRadius.circular(14),border:Border.all(color:showCorrect?const Color(0xFF76D6A2):selected?const Color(0xFFBDA9FF):Colors.white12)),
                    child:Row(children:[Icon(showCorrect?Icons.check_circle:Icons.radio_button_unchecked,color:showCorrect?const Color(0xFF76D6A2):Colors.white54),const SizedBox(width:12),Expanded(child:Text(option,style:const TextStyle(fontWeight:FontWeight.w600))),if(showCorrect)const Text('+100',style:TextStyle(color:Color(0xFF76D6A2),fontWeight:FontWeight.bold))]),
                  ),
                ));
              }),
              if(_feedback!=null) Container(margin:const EdgeInsets.only(top:8),padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:_feedback!.startsWith('Doğru')?const Color(0xFF174936):const Color(0xFF513A32),borderRadius:BorderRadius.circular(12)),child:Text(_feedback!,style:const TextStyle(fontWeight:FontWeight.w600))),
              if(_answered) Padding(padding:const EdgeInsets.only(top:12),child:Text(challenge.explanation,style:const TextStyle(color:Colors.white70,height:1.4))),
              if(_answered) Padding(padding:const EdgeInsets.only(top:12),child:FilledButton(onPressed:()=>setState(()=>_feedback=null),child:const Text('Sonraki istasyon'))),
            ]))
          else Container(padding:const EdgeInsets.all(20),decoration:BoxDecoration(color:const Color(0xFF174536),borderRadius:BorderRadius.circular(18)),child:Column(children:[const Icon(Icons.emoji_events_rounded,size:54,color:Color(0xFFFFD477)),const SizedBox(height:8),const Text('Parkuru tamamladın!',style:TextStyle(fontSize:23,fontWeight:FontWeight.bold)),Text('Toplam puanın: ${mine['score']??0}',style:const TextStyle(fontSize:18))])),
          const SizedBox(height:20),
          const Text('CANLI YARIŞ SIRALAMASI',style:TextStyle(fontWeight:FontWeight.bold,color:Color(0xFFBDA9FF),letterSpacing:1)),
          const SizedBox(height:8),
          ...sorted.asMap().entries.map((e){final p=e.value;final finished=p['completed']==true;return Card(color:const Color(0xFF292440),child:ListTile(leading:CircleAvatar(backgroundColor:e.key==0?const Color(0xFF7054A5):null,child:Text('${e.key+1}')),title:Text(p['display_name'] as String? ?? 'Oyuncu'),subtitle:Text(finished?'Parkur tamamlandı':'${p['step_index']??0}/6 görev'),trailing:Text('${p['score']??0} puan',style:const TextStyle(fontWeight:FontWeight.bold,color:Color(0xFFFFD477)))));}),
          const SizedBox(height:10),
          const Text('Ekipman tanıma ve güvenli temizlik simülasyonu. Tütün hazırlama veya yakma tarifi içermez.',style:TextStyle(fontSize:11,color:Colors.white38),textAlign:TextAlign.center),
          TextButton(onPressed:()async{await RoomSessionStore.clear();if(context.mounted)Navigator.of(context).popUntil((r)=>r.isFirst);},child:const Text('Ana sayfaya dön')),
        ],
      ),
    );
  }
}
