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

class _NargileRaceScreenState extends State<NargileRaceScreen> {
  static const steps = <Map<String, dynamic>>[
    {'title':'Gövdeyi tanı','detail':'Gövdeyi tabanın bağlantı yuvasına doğru şekilde oturt.','icon':Icons.vertical_align_bottom_rounded,'part':'Gövde'},
    {'title':'Tabanı kontrol et','detail':'Simülasyondaki su seviyesi işaretini güvenli aralıkta doğrula.','icon':Icons.water_drop_rounded,'part':'Su seviyesi kontrolü'},
    {'title':'Tepsiyi yerleştir','detail':'Tepsinin gövde üzerinde dengeli durduğunu kontrol et.','icon':Icons.circle_outlined,'part':'Tepsi'},
    {'title':'Başlığı tanı','detail':'Başlığın bağlantı yüzeyini ve oturuşunu görsel olarak kontrol et.','icon':Icons.restaurant_menu_rounded,'part':'Başlık'},
    {'title':'Hortum bağlantısını kontrol et','detail':'Hortum girişinin ve bağlantı contasının sağlam olduğunu doğrula.','icon':Icons.cable_rounded,'part':'Hortum ve conta'},
    {'title':'Son güvenlik kontrolü','detail':'Parçaların sağlamlığını ve temiz ekipman kontrol listesini tamamla.','icon':Icons.verified_rounded,'part':'Kontrol listesi'},
  ];
  Timer? _poll;
  Map<String,dynamic>? _state;
  bool _busy=false;
  String? _error;
  @override
  void initState(){super.initState();_load();_poll=Timer.periodic(const Duration(seconds:2),(_)=>_load());}
  @override
  void dispose(){_poll?.cancel();super.dispose();}
  Future<void> _load() async {
    if(_busy)return;
    try { final v=await OdaBackend.fetchNargileRaceState(widget.roomId); if(mounted)setState(()=>_state=v); }
    catch(e){if(mounted)setState(()=>_error='Yarışma bilgisi alınamadı.');}
  }
  Future<void> _completeStep() async {
    if(_busy||_state==null)return;
    final me=_state!['my_user_id'] as String;
    final players=List<Map<String,dynamic>>.from(_state!['players'] as List? ?? const []);
    final mine=players.firstWhere((p)=>p['user_id']==me,orElse:()=>{});
    final index=(mine['step_index'] as int?)??0;
    if(index>=steps.length)return;
    setState(()=>_busy=true);
    try {
      await OdaBackend.submitNargileRaceStep(widget.roomId,index);
      await _load();
    } catch(e) {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Bu adım sırada değil veya zaten tamamlandı.')));
    } finally {if(mounted)setState(()=>_busy=false);}
  }
  @override
  Widget build(BuildContext context){
    final players=List<Map<String,dynamic>>.from(_state?['players'] as List? ?? const []);
    final me=_state?['my_user_id'];
    final mine=players.firstWhere((p)=>p['user_id']==me,orElse:()=>{});
    final index=(mine['step_index'] as int?)??0;
    final done=index>=steps.length;
    final current=done?steps.last:steps[index];
    final sorted=[...players]..sort((a,b){
      final x=(b['step_index'] as int? ?? 0).compareTo(a['step_index'] as int? ?? 0);
      return x!=0?x:(b['score'] as int? ?? 0).compareTo(a['score'] as int? ?? 0);
    });
    return Scaffold(
      appBar:AppBar(title:const Text('🫧 Nargile Atölyesi • Yarış')),
      body:_state==null?Center(child: _error!=null?Text(_error!):const CircularProgressIndicator()):ListView(
        padding:const EdgeInsets.all(18),
        children:[
          Container(padding:const EdgeInsets.all(18),decoration:BoxDecoration(color:const Color(0xFF28223F),borderRadius:BorderRadius.circular(20)),
            child:Column(children:[
              const Icon(Icons.precision_manufacturing_rounded,size:42,color:Color(0xFFBDA9FF)),
              const SizedBox(height:8),
              Text(done?'Parkur tamamlandı!':'Atölye parkuru',style:const TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
              const SizedBox(height:5),
              Text(done?'Puanın: ${mine['score']??0}':'6 istasyonu rakiplerinden önce tamamla.',style:const TextStyle(color:Colors.white70)),
              const SizedBox(height:14),
              LinearProgressIndicator(value:index/steps.length,minHeight:9,borderRadius:BorderRadius.circular(9)),
              const SizedBox(height:6),
              Text('$index / ${steps.length} istasyon',style:const TextStyle(color:Colors.white60)),
            ])),
          const SizedBox(height:16),
          if(!done) Container(padding:const EdgeInsets.all(20),decoration:BoxDecoration(color:const Color(0xFF211D38),borderRadius:BorderRadius.circular(20),border:Border.all(color:const Color(0xFF8066D9))),
            child:Column(children:[
              Icon(current['icon'] as IconData,size:58,color:const Color(0xFFBDA9FF)),
              const SizedBox(height:10),
              Text('İSTASYON ${index+1}',style:const TextStyle(color:Colors.white54,fontWeight:FontWeight.bold)),
              const SizedBox(height:6),
              Text(current['title'] as String,style:const TextStyle(fontSize:21,fontWeight:FontWeight.bold),textAlign:TextAlign.center),
              const SizedBox(height:8),
              Text(current['detail'] as String,textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,height:1.4)),
              const SizedBox(height:16),
              FilledButton.icon(onPressed:_busy?null:_completeStep,icon:const Icon(Icons.check_circle_outline),label:Text(_busy?'Kontrol ediliyor...':'İstasyonu tamamla')),
            ]))
          else Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:const Color(0xFF174536),borderRadius:BorderRadius.circular(16)),child:const Text('Harika! Ekipman tanıma ve güvenli kurulum kontrol parkurunu tamamladın.',textAlign:TextAlign.center)),
          const SizedBox(height:20),
          const Text('CANLI SIRALAMA',style:TextStyle(fontWeight:FontWeight.bold,color:Color(0xFFBDA9FF))),
          const SizedBox(height:8),
          ...sorted.asMap().entries.map((e){
            final p=e.value; final finished=p['completed']==true;
            return Card(color:const Color(0xFF292440),child:ListTile(
              leading:CircleAvatar(child:Text('${e.key+1}')),
              title:Text(p['display_name'] as String? ?? 'Oyuncu'),
              subtitle:Text(finished?'Parkur tamamlandı':'${p['step_index']??0}/6 istasyon'),
              trailing:Text('${p['score']??0} puan',style:const TextStyle(fontWeight:FontWeight.bold,color:Color(0xFFBDA9FF))),
            ));
          }),
          const SizedBox(height:10),
          const Text('Bu oyun tütün hazırlama veya yakma tarifi içermez. Ekipman tanıma, temizlik ve güvenli kurulum kontrolü simülasyonudur.',style:TextStyle(fontSize:11,color:Colors.white38),textAlign:TextAlign.center),
          TextButton(onPressed:()async{await RoomSessionStore.clear();if(context.mounted)Navigator.of(context).popUntil((r)=>r.isFirst);},child:const Text('Ana sayfaya dön')),
        ],
      ),
    );
  }
}
