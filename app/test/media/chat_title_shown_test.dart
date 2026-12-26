import 'package:dsh_app/ui/chat/media/media_format.dart' show chatTitleShown;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('chat titles never expose app notes', () {
    expect(chatTitleShown('<dsh-note>人设：明日香</dsh-note>\n今天的计划'), '今天的计划');
    expect(chatTitleShown('<dsh-note>人设：绫波丽</dsh-note>\n〔生成图像 · 3:4 · 2 张 · Seedream 5.0〕 画一只橘猫'), '画一只橘猫');
    expect(chatTitleShown('窗台上的橘猫'), '窗台上的橘猫');
    expect(chatTitleShown('〔生成图像 · 3:4 · 2 张 · Seedream 5.0〕 猫'), '猫');
  });
}
