import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/src/renderer/glass_backdrop_group.dart';
import 'package:liquid_glass_widgets/src/renderer/glass_backdrop_group_boundary.dart';

void main() {
  Future<void> pumpGroup(
    WidgetTester tester, {
    required bool hidden,
    bool secondMember = false,
  }) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: GlassBackdropGroup.hoisted(
          backdrop: const SizedBox(width: 200, height: 100),
          overlay: Row(
            children: [
              Offstage(
                offstage: hidden,
                child: const RepaintBoundary(
                  child: _GlassMember(key: ValueKey('first')),
                ),
              ),
              if (secondMember) const _GlassMember(key: ValueKey('second')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  RenderGlassBackdropGroupBoundary group(WidgetTester tester) =>
      tester.renderObject<RenderGlassBackdropGroupBoundary>(
        find.byType(GlassBackdropGroupBoundary),
      );

  testWidgets('offstage glass releases its retained frost and membership', (
    tester,
  ) async {
    await pumpGroup(tester, hidden: false);
    final boundary = group(tester);
    final member = tester.renderObject<_RenderGlassMember>(
      find.byKey(const ValueKey('first')),
    );
    expect(boundary.memberCount, 1);
    expect(boundary.hoistedCount, 1);
    expect(member.frost.layer!.parent, isNotNull);

    await pumpGroup(tester, hidden: true);
    expect(member.attached, isTrue);
    expect(boundary.memberCount, 0);
    expect(boundary.hoistedCount, 0);
    expect(member.frost.layer!.parent, isNull);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('retained glass rejoins after returning from offstage', (
    tester,
  ) async {
    await pumpGroup(tester, hidden: false);
    final member = tester.renderObject<_RenderGlassMember>(
      find.byKey(const ValueKey('first')),
    );
    await pumpGroup(tester, hidden: true);
    await pumpGroup(tester, hidden: false);

    expect(
      tester.renderObject(find.byKey(const ValueKey('first'))),
      same(member),
    );
    expect(group(tester).memberCount, 1);
    expect(group(tester).hoistedCount, 1);
    expect(member.frost.layer!.parent, isNotNull);
  });

  testWidgets('hiding one member preserves the visible member frost', (
    tester,
  ) async {
    await pumpGroup(tester, hidden: false, secondMember: true);
    final visible = tester.renderObject<_RenderGlassMember>(
      find.byKey(const ValueKey('second')),
    );
    final frost = visible.frost.layer;
    expect(group(tester).hoistedCount, 2);

    await pumpGroup(tester, hidden: true, secondMember: true);
    expect(group(tester).memberCount, 1);
    expect(group(tester).hoistedCount, 1);
    expect(visible.frost.layer, same(frost));
    expect(frost!.parent, isNotNull);
  });
}

/// Exercises the production group lifecycle without requiring a GPU shader on
/// the host test engine. Its retained frost has the same ownership as real glass.
class _GlassMember extends SingleChildRenderObjectWidget {
  const _GlassMember({super.key})
    : super(child: const SizedBox.square(dimension: 40));

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderGlassMember();
}

class _RenderGlassMember extends RenderProxyBox {
  final frost = LayerHandle<OffsetLayer>();
  RenderGlassBackdropGroupBoundary? _group;

  @override
  void paint(PaintingContext context, Offset offset) {
    final next = enclosingBackdropGroup(this);
    if (!identical(next, _group)) _group?.leave(this);
    _group = next;
    next?.join(this);
    next?.setMemberHasPass1(this, true);
    next?.setHoisted(this, frost.layer ??= OffsetLayer(), offset & size);
    super.paint(context, offset);
  }

  @override
  void detach() {
    _group?.leave(this);
    _group = null;
    super.detach();
  }

  @override
  void dispose() {
    frost.layer = null;
    super.dispose();
  }
}
