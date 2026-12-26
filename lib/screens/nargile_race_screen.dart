// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:model_viewer_plus/model_viewer_plus.dart';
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
  bool _answered=false;
  double _gauge=0.5;
  final Set<int> _cleaned= <int>{};
  final Set<int> _checked= <int>{};
  String? _placedPart;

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

  Future<void> _finishTask(int index) async {
    if(_busy||_answered)return;
    setState(()=>_busy=true);
    try{
      await OdaBackend.submitNargileRaceStep(widget.roomId,index);
      if(mounted)setState(()=>_answered=true);
      await _load();
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Görev kaydedilemedi. Tekrar dene.')));
    }finally{if(mounted)setState(()=>_busy=false);}
  }

  Widget _partChip(String label,IconData icon){
    return Draggable<String>(
      data:label,
      feedback:Material(color:Colors.transparent,child:Container(padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:const Color(0xFF7054A5),borderRadius:BorderRadius.circular(14)),child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(icon,color:Colors.white),const SizedBox(width:6),Text(label,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.bold))]))),
      childWhenDragging:Opacity(opacity:.25,child:_chip(label,icon)),
      child:_chip(label,icon),
    );
  }
  Widget _chip(String label,IconData icon)=>Container(padding:const EdgeInsets.symmetric(horizontal:12,vertical:13),decoration:BoxDecoration(color:const Color(0xFF39304F),borderRadius:BorderRadius.circular(14),border:Border.all(color:Colors.white24)),child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(icon,color:const Color(0xFFD5C7FF)),const SizedBox(width:7),Text(label,style:const TextStyle(fontWeight:FontWeight.w600))]));
  Widget _dropTarget(String label,String expected,IconData icon){
    return DragTarget<String>(
      onWillAcceptWithDetails:(d)=>d.data==expected,
      onAcceptWithDetails:(d)=>setState(()=>_placedPart=d.data),
      builder:(context,candidates,rejected)=>AnimatedContainer(duration:const Duration(milliseconds:200),width:150,height:112,decoration:BoxDecoration(color:_placedPart==expected?const Color(0xFF174936):const Color(0xFF151222),borderRadius:BorderRadius.circular(18),border:Border.all(color:candidates.isNotEmpty?const Color(0xFF9D86F5):Colors.white30,width:2)),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(_placedPart==expected?Icons.check_circle:icon,size:32,color:_placedPart==expected?const Color(0xFF7EE0A8):const Color(0xFFBDA9FF)),const SizedBox(height:6),Text(_placedPart==expected?expected:label,textAlign:TextAlign.center,style:const TextStyle(fontWeight:FontWeight.bold))])),
    );
  }

  Widget _miniGame(int index){
    switch(index){
      case 0:
        return Column(children:[
          const Text('Sürükle ve doğru yuvaya bırak',style:TextStyle(color:Colors.white70)),
          const SizedBox(height:18),
          _dropTarget('Gövde yuvası','Gövde',Icons.vertical_align_bottom),
          const SizedBox(height:18),
          Wrap(alignment:WrapAlignment.center,spacing:10,runSpacing:10,children:[
            _partChip('Tepsi',Icons.circle_outlined),_partChip('Gövde',Icons.height),_partChip('Hortum',Icons.cable),_partChip('Maşa',Icons.build),
          ]),
          if(_placedPart=='Gövde')_successButton(index,'Gövde doğru yerleşti! Devam et'),
        ]);
      case 1:
        return Column(children:[
          const Text('Dokunup kaydırarak seviye göstergesini ayarla',style:TextStyle(color:Colors.white70)),
          const SizedBox(height:18),
          Container(height:150,width:110,decoration:BoxDecoration(border:Border.all(color:Colors.white54,width:3),borderRadius:BorderRadius.circular(28),color:Colors.white.withValues(alpha:.04)),child:Stack(alignment:Alignment.bottomCenter,children:[
            AnimatedContainer(duration:const Duration(milliseconds:180),height:120*_gauge,width:104,decoration:const BoxDecoration(color:Color(0xFF5A9BC5),borderRadius:BorderRadius.vertical(bottom:Radius.circular(24)))),
            Positioned(top:38,child:Container(width:112,height:3,color:const Color(0xFF9BE3B4))),
            const Positioned(top:12,child:Text('GÜVENLİ İŞARET',style:TextStyle(fontSize:9,color:Colors.white))),
          ])),
          Slider(value:_gauge,min:.1,max:.95,onChanged:(v)=>setState(()=>_gauge=v)),
          Text((_gauge-.5).abs()<.07?'İşaret hizasında': 'İşareti hizala',style:const TextStyle(color:Colors.white70)),
          if((_gauge-.5).abs()<.07)_successButton(index,'Seviye kontrolünü tamamla'),
        ]);
      case 2:
        return Column(children:[
          const Text('Tepsiyi gövdenin üstüne sürükle',style:TextStyle(color:Colors.white70)),
          const SizedBox(height:18),
          _dropTarget('Tepsi yuvası','Tepsi',Icons.circle_outlined),
          const SizedBox(height:18),
          Wrap(spacing:12,children:[_partChip('Hortum',Icons.cable),_partChip('Tepsi',Icons.circle_outlined),_partChip('Conta',Icons.circle)]),
          if(_placedPart=='Tepsi')_successButton(index,'Tepsi yerine oturdu'),
        ]);
      case 3:
        return Column(children:[
          const Text('Başlık şeklini seç ve dokun',style:TextStyle(color:Colors.white70)),
          const SizedBox(height:16),
          Wrap(alignment:WrapAlignment.center,spacing:14,runSpacing:14,children:[
            _shapeChoice('Başlık',Icons.rice_bowl_rounded,index),_shapeChoice('Tepsi',Icons.circle_outlined,index),_shapeChoice('Gövde',Icons.height,index),
          ]),
        ]);
      case 4:
        return Column(children:[
          const Text('Bağlantı noktalarındaki temizlik ve conta kontrol noktalarına dokun',textAlign:TextAlign.center,style:TextStyle(color:Colors.white70)),
          const SizedBox(height:18),
          Wrap(alignment:WrapAlignment.center,spacing:12,runSpacing:12,children:List.generate(4,(i)=>InkWell(onTap:()=>setState(()=>_cleaned.add(i)),child:AnimatedContainer(duration:const Duration(milliseconds:180),width:105,height:90,decoration:BoxDecoration(color:_cleaned.contains(i)?const Color(0xFF174936):const Color(0xFF39304F),borderRadius:BorderRadius.circular(14),border:Border.all(color:Colors.white24)),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(_cleaned.contains(i)?Icons.check_circle:Icons.cleaning_services,color:_cleaned.contains(i)?const Color(0xFF7EE0A8):const Color(0xFFBDA9FF)),Text('Kontrol ${i+1}',style:const TextStyle(fontSize:12))])))),
          ),
          if(_cleaned.length==4)_successButton(index,'Tüm noktalar temiz ve sağlam'),
        ]);
      default:
        const labels=['Parçalar temiz','Çatlak kontrolü','Conta sağlam','Bağlantılar sabit'];
        return Column(children:[
          const Text('Son güvenlik kontrolünü tamamla',style:TextStyle(color:Colors.white70)),
          const SizedBox(height:12),
          ...List.generate(labels.length,(i)=>CheckboxListTile(value:_checked.contains(i),onChanged:(v)=>setState(()=>v==true?_checked.add(i):_checked.remove(i)),title:Text(labels[i]),activeColor:const Color(0xFF7EE0A8),contentPadding:EdgeInsets.zero)),
          if(_checked.length==4)_successButton(index,'Son kontrolü bitir'),
        ]);
    }
  }
  Widget _successButton(int index,String label)=>Padding(padding:const EdgeInsets.only(top:18),child:FilledButton.icon(onPressed:_busy?null:()=>_finishTask(index),icon:const Icon(Icons.check_circle),label:Text(label)));
  Widget _shapeChoice(String label,IconData icon,int index)=>InkWell(onTap:()=>label=='Başlık'?_finishTask(index):ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Bu parça değil, tekrar dene.'))),child:Container(width:100,height:100,decoration:BoxDecoration(color:const Color(0xFF39304F),borderRadius:BorderRadius.circular(16),border:Border.all(color:Colors.white24)),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(icon,size:38,color:const Color(0xFFD5C7FF)),Text(label)])));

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
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF211D38),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: const Color(0xFF8066D9)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.view_in_ar_rounded, color: Color(0xFFD5C7FF)),
                    SizedBox(width: 8),
                    Text('3D EKİPMAN MASASI', style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1)),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: const SizedBox(
                    height: 300,
                    child: ModelViewer(
                      src: 'assets/models/hookah.gltf',
                      alt: 'Cam hazne, metal gövde, tepsi ve seramik lüleden oluşan 3D nargile ekipmanı',
                      backgroundColor: const Color(0xFF171326),
                      cameraControls: true,
                      autoRotate: true,
                      autoRotateDelay: 1800,
                      rotationPerSecond: '18deg',
                      disableZoom: false,
                      ar: false,
                      shadowIntensity: 1,
                      exposure: 1.15,
                      cameraOrbit: '25deg 70deg 3.2m',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Modeli parmağınla döndür, iki parmakla yakınlaştır. Bu ilk 3D prototipte parçalar ayrı 3D nesneler; görev içi parça seçme ve sürükleme etkileşimini sonraki aşamada bağlayacağız.',
                  style: TextStyle(color: Colors.white60, fontSize: 12, height: 1.35),
                ),
              ],
            ),
          ),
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
              _miniGame(index),
              if(_answered) Padding(padding:const EdgeInsets.only(top:12),child:Text('Görev tamamlandı! ${challenge.explanation}',style:const TextStyle(color:Colors.white70,height:1.4))),
              if(_answered) Padding(padding:const EdgeInsets.only(top:12),child:FilledButton(onPressed:()=>setState(()=>_answered=false),child:const Text('Sonraki istasyon'))),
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
