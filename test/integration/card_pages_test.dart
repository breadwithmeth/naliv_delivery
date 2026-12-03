import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:naliv_delivery/design/theme.dart';
import 'package:naliv_delivery/features/checkout/ui/payment_success_page.dart';
import 'package:naliv_delivery/model/cart_item.dart';
import 'package:naliv_delivery/pages/login_page.dart';
import 'package:naliv_delivery/pages/order_detail_page.dart';
import 'package:naliv_delivery/pages/payment_method_page.dart';
import 'package:naliv_delivery/pages/payment_notice_page.dart';
import 'package:naliv_delivery/pages/profile_cards_page.dart';
import 'package:naliv_delivery/ui/kaspi_payment.dart';
import 'package:naliv_delivery/services/auth_service.dart';
import 'package:naliv_delivery/utils/order_payment_guard.dart';
import 'package:naliv_delivery/utils/cart_provider.dart';
import 'package:naliv_delivery/ui/payment_method_tile.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/haptic_calls.dart';

http.Response _response(Object? cards) => http.Response(
    jsonEncode({
      'success': true,
      'data': {'cards': cards},
    }),
    200,
    headers: {'content-type': 'application/json'});

Map<String, Object> _card(String id) =>
    {'id': id, 'mask': '**** **** **** 4444'};

/// The visible mask, ignoring the invisible break opportunities that keep it from
/// wrapping inside a digit group.
Finder _maskText(String mask) => find.byWidgetPredicate((widget) =>
    widget is Text && widget.data?.replaceAll('\u200B', '') == mask);

Future<void> _pumpPage(
  WidgetTester tester,
  Widget page, {
  CartProvider? cart,
  bool settle = true,
}) async {
  await tester.binding.setSurfaceSize(const Size(375, 812));
  final app = MaterialApp(
    theme: AppTheme.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        padding: const EdgeInsets.only(top: 48, bottom: 34),
      ),
      child: child!,
    ),
    home: page,
  );
  await tester.pumpWidget(cart == null
      ? app
      : ChangeNotifierProvider<CartProvider>.value(value: cart, child: app));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> _showControl(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    final scrollable = find.byType(Scrollable).first;
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pump();
    await tester.scrollUntilVisible(target, 200, scrollable: scrollable);
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: .3);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() =>
      SharedPreferences.setMockInitialValues({'auth_token': 'fixture-only'}));

  testWidgets(
      'failed profile read is an error rather than an empty card book and retry recovers',
      (tester) async {
    var failed = true;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        expect(request.url.queryParameters, {'source': 'halyk'});
        return failed
            ? http.Response('unavailable', 503)
            : _response([_card('server-a')]);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(tester, const ProfileCardsPage());
      expect(find.text('Добавленных карт нет'), findsNothing);
      expect(find.text('Повторить'), findsOneWidget);
      expect(
          tester
              .widget<FilledButton>(
                  find.byKey(const ValueKey('add-card-button')))
              .onPressed,
          isNotNull);
      failed = false;
      await tester.tap(find.text('Повторить'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('saved-card-server-a')), findsOneWidget);
      expect(find.text('Повторить'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });

  for (final explicitCheck in [true, false]) {
    testWidgets(
      'a verified binding ${explicitCheck ? 'after an explicit check clicks once' : 'on resume stays quiet'}',
      (tester) async {
    final calls = recordHapticCalls(tester);
    var reads = 0;
    var cards = [_card('old')];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards' &&
          request.url.query == 'source=halyk') {
        reads++;
        return _response(cards);
      }
      if (request.method == 'POST' &&
          request.url.path == '/api/payments/generate-add-card-link') {
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'addCardLink': 'https://fixture-bank.example/card/attach'
              }
            }),
            200);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(
          tester, ProfileCardsPage(openCardForm: (_) async => true));
      await tester.tap(find.byKey(const ValueKey('add-card-button')));
      await tester.pumpAndSettle();
      expect(
          find.text('Новая карта сохранена и готова к оплате'), findsNothing);
      expect(
          tester
              .widget<FilledButton>(
                  find.byKey(const ValueKey('add-card-button')))
              .onPressed,
          isNull);
      expect(calls, isEmpty);
      if (explicitCheck) {
        await tester.tap(find.byKey(const ValueKey('refresh-card-list')));
        await tester.pumpAndSettle();
        expect(find.text('Новая карта сохранена и готова к оплате'),
            findsNothing);
        expect(find.byKey(const ValueKey('cancel-card-add')), findsOneWidget);
        expect(calls, isEmpty);
      }
      final readsBefore = reads;
      cards = [_card('new')];
      if (explicitCheck) {
        await tester.tap(find.byKey(const ValueKey('refresh-card-list')));
      } else {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await tester.pump();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
      await tester.pumpAndSettle();
      expect(reads, readsBefore + 1);
      expect(
          find.text('Новая карта сохранена и готова к оплате'), findsOneWidget);
      expect(find.byKey(const ValueKey('saved-card-new')), findsOneWidget);
      expect(find.byKey(const ValueKey('cancel-card-add')), findsNothing);
      expect(calls, explicitCheck ? [selectionClick] : isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(calls, explicitCheck ? [selectionClick] : isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets(
      'failed launch offers retry and opened-form cancellation restores adding without success',
      (tester) async {
    var opened = false;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        expect(request.url.queryParameters, {'source': 'halyk'});
        return _response([_card('old')]);
      }
      if (request.method == 'POST' &&
          request.url.path == '/api/payments/generate-add-card-link') {
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'addCardLink': 'https://fixture-bank.example/card/attach'
              }
            }),
            200);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(
          tester, ProfileCardsPage(openCardForm: (_) async => opened));
      await tester.tap(find.byKey(const ValueKey('add-card-button')));
      await tester.pumpAndSettle();
      expect(find.text('Открыть форму снова'), findsOneWidget);
      expect(
          find.text('Новая карта сохранена и готова к оплате'), findsNothing);
      opened = true;
      await tester.tap(find.byKey(const ValueKey('add-card-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cancel-card-add')));
      await tester.pumpAndSettle();
      expect(find.text('Добавить новую карту'), findsOneWidget);
      expect(
          tester
              .widget<FilledButton>(
                  find.byKey(const ValueKey('add-card-button')))
              .onPressed,
          isNotNull);
      expect(
          find.text('Новая карта сохранена и готова к оплате'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets(
      'payment read failure never selects a saved card, while explicit Kaspi remains supported',
      (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        return _response(null);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(
          tester,
          const PaymentMethodPage(orderData: {
            'order_id': 'fixture-order',
            'payable_amount': 1200
          }));
      expect(find.text('Добавленных карт нет'), findsNothing);
      expect(find.text('Повторить'), findsOneWidget);
      expect(
          tester
              .widget<FilledButton>(
                  find.byKey(const ValueKey('pay-order-button')))
              .onPressed,
          isNull);
      await tester.tap(find.byKey(const ValueKey('payment-kaspi')));
      await tester.pump();
      expect(
          tester
              .widget<FilledButton>(
                  find.byKey(const ValueKey('pay-order-button')))
              .onPressed,
          isNotNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('payment checkmark and click follow only a different selection',
      (tester) async {
    final calls = recordHapticCalls(tester);
    final unexpected = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        return _response([_card('first'), _card('second')]);
      }
      unexpected.add(request);
      throw StateError('Unexpected fixture request: $request');
    });
    addTearDown(client.close);
    await http.runWithClient(() async {
      await _pumpPage(
        tester,
        const PaymentMethodPage(orderData: {
          'order_id': 'fixture-selection',
          'payable_amount': 1200,
        }),
      );
      final first = find.byKey(const ValueKey('payment-card-first'));
      final second = find.byKey(const ValueKey('payment-card-second'));
      final kaspi = find.byKey(const ValueKey('payment-kaspi'));
      final kaspiTile =
          find.ancestor(of: kaspi, matching: find.byType(PaymentMethodTile));
      Finder cardTile(Finder row) =>
          find.descendant(of: row, matching: find.byType(PaymentMethodTile));
      bool selected(Finder tile) =>
          tester.widget<PaymentMethodTile>(tile).selected;

      expect(selected(cardTile(first)), isTrue);
      await tester.tap(first);
      expect(calls, isEmpty);
      await tester.tap(kaspi);
      await tester.tap(kaspi); // Same frame, before the row updates.
      await tester.pumpAndSettle();
      expect(selected(kaspiTile), isTrue);
      expect(selected(cardTile(first)), isFalse);
      expect(calls, [selectionClick]);
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(selected(cardTile(second)), isTrue);
      expect(selected(kaspiTile), isFalse);
      expect(calls, [selectionClick, selectionClick]);
      expect(unexpected, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'with many cards the floating pay action fits and the list ends above it',
      (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        return _response([
          for (var i = 0; i < 6; i++)
            {'id': 'many-$i', 'mask': '**** **** **** 40$i${i + 1}'},
        ]);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(
          tester,
          const PaymentMethodPage(orderData: {
            'order_id': 'fixture-order',
            'payable_amount': 1200
          }));
      // One list: Kaspi.kz and the cards share a left edge and a width, and the Kaspi
      // logo is the full 112 dp mark.
      final kaspi = find.byKey(const ValueKey('payment-kaspi'));
      final firstCard = find.byKey(const ValueKey('payment-card-many-0'));
      expect(tester.getTopLeft(kaspi).dx, tester.getTopLeft(firstCard).dx);
      expect(tester.getSize(kaspi).width, tester.getSize(firstCard).width);
      expect(tester.getSize(find.byType(KaspiLogo)).width, closeTo(112, 0.01));

      final pay = find.byKey(const ValueKey('pay-order-button'));
      final payRect = tester.getRect(pay);
      expect(payRect.left, greaterThan(tester.getTopLeft(firstCard).dx));
      expect(payRect.right, lessThan(tester.getTopRight(firstCard).dx));
      expect(payRect.width, greaterThan(300));
      expect(payRect.bottom, lessThanOrEqualTo(812 - 34));

      // At the end of the list nothing is left under the bar.
      final scrollable =
          tester.state<ScrollableState>(find.byType(Scrollable).first);
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('payment-card-many-5')), findsOneWidget);
      expect(tester.getBottomLeft(find.text('Обновить список')).dy,
          lessThanOrEqualTo(payRect.top));
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });
  testWidgets(
      'completed historical payment preserves the current cart and opens real order history',
      (tester) async {
    final cart = CartProvider();
    await cart.bindBusiness(1);
    cart.addItem(CartItem(
        itemId: 83,
        name: 'Другой товар',
        price: 1000,
        quantity: 2,
        stepQuantity: 1,
        selectedVariants: [],
        promotions: []));
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        return _response([_card('server-a')]);
      }
      if (request.method == 'POST' &&
          request.url.path == '/api/orders/902/pay') {
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {'payment_status': 'completed'}
            }),
            200);
      }
      if (request.method == 'GET' &&
          request.url.path == '/api/orders/my-orders') {
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'orders': [
                  {
                    'order_id': 902,
                    'order_price': 1200,
                    'status': '0',
                    'payment_status': 'completed'
                  },
                ]
              }
            }),
            200);
      }
      if (request.method == 'GET' && request.url.path == '/api/bonuses') {
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {'totalBonuses': 0, 'bonusHistory': <Object>[]},
            }),
            200);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(
          tester,
          const PaymentMethodPage(orderData: {
            'order_id': 902,
            'business_id': 1,
            'payable_amount': 1200,
          }),
          cart: cart);
      await _showControl(
          tester, find.byKey(const ValueKey('payment-card-server-a')));
      await tester.tap(find.byKey(const ValueKey('payment-card-server-a')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pay-order-button')));
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<PaymentSuccessPage>(find.byType(PaymentSuccessPage))
              .orderId,
          '902');
      expect(cart.items.single.itemId, 83);
      expect(cart.items.single.quantity, 2);
      await tester.tap(find.byKey(const ValueKey('payment-success-orders')));
      await tester.pumpAndSettle();
      // «Отслеживать заказ» opens the paid order itself, not a list.
      expect(find.byType(OrderDetailPage), findsOneWidget);
      expect(
          tester
              .widget<OrderDetailPage>(find.byType(OrderDetailPage))
              .order['order_id'],
          '902');
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    cart.dispose();
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets(
      'pending card payment cannot show success or submit another charge',
      (tester) async {
    var charges = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        return _response([_card('server-a')]);
      }
      if (request.method == 'POST' &&
          request.url.path == '/api/orders/902/pay') {
        charges++;
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {'payment_status': 'pending'}
            }),
            200);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(
          tester,
          const PaymentMethodPage(orderData: {
            'order_id': 902,
            'business_id': 1,
            'payable_amount': 1200,
          }));
      await _showControl(
          tester, find.byKey(const ValueKey('payment-card-server-a')));
      await tester.tap(find.byKey(const ValueKey('payment-card-server-a')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pay-order-button')));
      await tester.pumpAndSettle();
      expect(find.byType(PaymentSuccessPage), findsNothing);
      expect(
          tester
              .widget<FilledButton>(
                  find.byKey(const ValueKey('pay-order-button')))
              .onPressed,
          isNull);
      expect(
          find.byKey(const ValueKey('payment-pending-orders')), findsOneWidget);
      expect(charges, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets(
      'malformed charge acknowledgment locks resubmission instead of treating it as refusal',
      (tester) async {
    var charges = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        return _response([_card('server-a')]);
      }
      if (request.method == 'POST' &&
          request.url.path == '/api/orders/902/pay') {
        charges++;
        return http.Response('{unreadable', 200);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(
          tester,
          const PaymentMethodPage(orderData: {
            'order_id': 902,
            'business_id': 1,
            'payable_amount': 1200,
          }));
      await _showControl(
          tester, find.byKey(const ValueKey('payment-card-server-a')));
      await tester.tap(find.byKey(const ValueKey('payment-card-server-a')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('pay-order-button')));
      await tester.pumpAndSettle();
      expect(find.byType(PaymentSuccessPage), findsNothing);
      expect(
          find.byKey(const ValueKey('payment-pending-orders')), findsOneWidget);
      expect(
          tester
              .widget<FilledButton>(
                  find.byKey(const ValueKey('pay-order-button')))
              .onPressed,
          isNull);
      expect(charges, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets(
      'payment retains actual selected identity and disables it after a failed refresh',
      (tester) async {
    var failed = false;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        return failed
            ? http.Response('unavailable', 503)
            : _response([
                {
                  'id': 'local-row',
                  'halyk_id': 'bank-a',
                  'card_mask': '**** **** **** 4444'
                },
                {'halyk_id': 'bank-b', 'card_mask': '**** **** **** 4949'},
              ]);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(
          tester,
          const PaymentMethodPage(orderData: {
            'order_uuid': 'fixture-order',
            'total_amount': 1200
          }));
      final row = find.byKey(const ValueKey('payment-card-bank-b'));
      await _showControl(tester, row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pump();
      expect(
          tester
              .widget<FilledButton>(
                  find.byKey(const ValueKey('pay-order-button')))
              .onPressed,
          isNotNull);
      failed = true;
      final refresh = find.byKey(const ValueKey('refresh-card-list'));
      await _showControl(tester, refresh);
      await tester.pumpAndSettle();
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(
          tester
              .widget<FilledButton>(
                  find.byKey(const ValueKey('pay-order-button')))
              .onPressed,
          isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets(
      'profile and payment stalled reads expose retry and ignore late data',
      (tester) async {
    for (final profile in [true, false]) {
      final stalled = Completer<http.Response>();
      var reads = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/api/user/cards') {
          expect(request.url.queryParameters, {'source': 'halyk'});
          expect(request.headers['Authorization'], 'Bearer fixture-only');
          if (++reads == 1) return stalled.future;
          return _response([_card('retried')]);
        }
        throw StateError(
            'Unexpected request: ${request.method} ${request.url}');
      });
      await http.runWithClient(() async {
        await _pumpPage(
          tester,
          profile
              ? const ProfileCardsPage()
              : const PaymentMethodPage(orderData: {'order_id': 902}),
          settle: false,
        );
        await tester.pump(const Duration(seconds: 13));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('retry-card-read')), findsOneWidget);
        expect(find.text('Добавленных карт нет'), findsNothing);
        await _showControl(
            tester, find.byKey(const ValueKey('retry-card-read')));
        await tester.tap(find.byKey(const ValueKey('retry-card-read')));
        await tester.pumpAndSettle();
        final prefix = profile ? 'saved-card' : 'payment-card';
        expect(find.byKey(ValueKey('$prefix-retried')), findsOneWidget);
        stalled.complete(_response([_card('late')]));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('$prefix-retried')), findsOneWidget);
        expect(find.byKey(ValueKey('$prefix-late')), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => client);
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets(
      'authentication loss hides chargeable rows and offers explicit sign-in',
      (tester) async {
    for (final profile in [true, false]) {
      var unauthorized = false;
      var reads = 0;
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == '/api/user/cards') {
          reads++;
          return unauthorized
              ? http.Response('Unauthorized', 401)
              : _response([_card('existing')]);
        }
        throw StateError(
            'Unexpected request: ${request.method} ${request.url}');
      });
      await http.runWithClient(() async {
        await _pumpPage(
          tester,
          profile
              ? const ProfileCardsPage()
              : const PaymentMethodPage(orderData: {'order_id': 902}),
        );
        unauthorized = true;
        await _showControl(
            tester, find.byKey(const ValueKey('refresh-card-list')));
        await tester.tap(find.byKey(const ValueKey('refresh-card-list')));
        await tester.pumpAndSettle();
        final prefix = profile ? 'saved-card' : 'payment-card';
        expect(find.byKey(ValueKey('$prefix-existing')), findsNothing);
        expect(find.byKey(const ValueKey('card-sign-in')), findsOneWidget);
        if (profile) {
          expect(
            tester
                .widget<FilledButton>(
                    find.byKey(const ValueKey('add-card-button')))
                .onPressed,
            isNull,
          );
        } else {
          expect(
            tester
                .widget<FilledButton>(
                    find.byKey(const ValueKey('pay-order-button')))
                .onPressed,
            isNull,
          );
        }
        await _showControl(tester, find.byKey(const ValueKey('card-sign-in')));
        await tester.tap(find.byKey(const ValueKey('card-sign-in')));
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);
        expect(reads, 2);
        await tester.pumpWidget(const SizedBox.shrink());
      }, () => client);
    }
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets(
      'bank collection summaries display without becoming charge identities',
      (tester) async {
    final chargedIds = <String>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        return _response([
          {
            'id': 'summary-row',
            'halyk_id': 'bank-safe',
            'card_mask': '****4444',
          },
          {'mask': '****1234'},
          {'id': 'pan', 'mask': '4111111111111111'},
        ]);
      }
      if (request.method == 'POST' &&
          request.url.path == '/api/orders/902/pay') {
        chargedIds.add(jsonDecode(request.body)['card_id'] as String);
        return http.Response(
            jsonEncode({
              'success': false,
              'data': {'payment_status': 'failed'},
            }),
            200);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(tester, const ProfileCardsPage());
      expect(
          find.byKey(const ValueKey('saved-card-bank-safe')), findsOneWidget);
      expect(_maskText('****1234'), findsOneWidget);
      expect(find.text('4111111111111111'), findsNothing);
      await _pumpPage(
          tester,
          const PaymentMethodPage(orderData: {
            'order_id': 902,
            'payable_amount': 1200,
          }));
      expect(find.byKey(const ValueKey('card-read-partial')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('payment-card-bank-safe')),
        200,
      );
      expect(
          find.byKey(const ValueKey('payment-card-bank-safe')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('payment-card-summary-row')), findsNothing);
      expect(find.byKey(const ValueKey('payment-card-pan')), findsNothing);
      final summary = find.byKey(const ValueKey('payment-card-summary-1'));
      await _showControl(tester, summary);
      await tester.tap(summary);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pay-order-button')));
      await tester.pumpAndSettle();
      expect(chargedIds, ['bank-safe']);
      expect(find.text('4111111111111111'), findsNothing);
      // A refused card payment keeps the card variant: FAQ banner, change method first,
      // retry second.
      expect(
          find.descendant(
              of: find.byType(PaymentNoticePage),
              matching: find.text('Не получается добавить карту?')),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey('payment-notice-retry')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('payment-notice-change')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets(
      'resume refreshes a loaded bank collection without claiming binding success',
      (tester) async {
    var cards = <Object?>[
      {'halyk_id': 'bank-existing', 'card_mask': '****4444'},
      {'halyk_id': 'bank-existing', 'card_mask': null},
    ];
    var reads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        reads++;
        return _response(cards);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(tester, const ProfileCardsPage());
      expect(find.byKey(const ValueKey('saved-card-bank-existing')),
          findsOneWidget);
      cards = [
        {'halyk_id': 'bank-existing', 'card_mask': '****4949'},
        {'halyk_id': 'bank-refreshed', 'card_mask': '****1234'},
      ];
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(reads, 2);
      expect(_maskText('****4949'), findsOneWidget);
      expect(find.byKey(const ValueKey('saved-card-bank-refreshed')),
          findsOneWidget);
      expect(
          find.text('Новая карта сохранена и готова к оплате'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('primary payable amount prefers server summary over echoed total',
      (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        return _response(<Object>[]);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(
          tester,
          const PaymentMethodPage(
            orderData: {
              'order_id': 'server-summary',
              'total_amount': 26340,
              'cost_summary': {'total_sum': 26370.25},
            },
            displayAmount: 26340,
            amountNotice: 'Сервер подтвердил другую сумму: 26 370,25 ₸',
          ));
      expect(find.text('26\u00a0370,25 ₸'), findsOneWidget);
      expect(find.text('26\u00a0340 ₸'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await _pumpPage(
          tester,
          const PaymentMethodPage(orderData: {
            'order_id': 'explicit-server-total',
            'payable_amount': 27000.5,
            'total_amount': 26340,
            'cost_summary': {'total_sum': 26370.25},
          }));
      expect(find.text('27\u00a0000,5 ₸'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('stalled bank preparation exposes retry without duplicate launch',
      (tester) async {
    final stalled = Completer<http.Response>();
    var links = 0;
    var launches = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        return _response([_card('existing')]);
      }
      if (request.method == 'POST' &&
          request.url.path == '/api/payments/generate-add-card-link') {
        if (++links == 1) return stalled.future;
        return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'addCardLink': 'https://fixture-bank.example/card/attach'
              },
            }),
            200);
      }
      throw StateError('Unexpected request: ${request.method} ${request.url}');
    });
    await http.runWithClient(() async {
      await _pumpPage(tester, ProfileCardsPage(openCardForm: (_) async {
        launches++;
        return true;
      }));
      await tester.tap(find.byKey(const ValueKey('add-card-button')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 13));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('retry-card-add')), findsOneWidget);
      expect(launches, 0);
      await tester.ensureVisible(find.byKey(const ValueKey('retry-card-add')));
      await tester.tap(find.byKey(const ValueKey('retry-card-add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('cancel-card-add')), findsOneWidget);
      expect(links, 2);
      expect(launches, 1);
      stalled.complete(http.Response(
          jsonEncode({
            'success': true,
            'data': {'addCardLink': 'https://fixture-bank.example/card/late'},
          }),
          200));
      await tester.pumpAndSettle();
      expect(launches, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    }, () => client);
    await tester.binding.setSurfaceSize(null);
  });

  testWidgets('account switch cannot launch a late prior-account bank form',
      (tester) async {
    await AuthService.bindAuthenticatedIdentity('card-account-a');
    addTearDown(() => AuthService.bindAuthenticatedIdentity(null));
    final link = Completer<http.Response>();
    final unknown = <String>[];
    var launches = 0;
    var linkRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        expect(request.url.queryParameters, {'source': 'halyk'});
        return request.headers['authorization'] == 'Bearer fixture-only'
            ? _response([_card('account-a-card')])
            : http.Response('unavailable', 503);
      }
      if (request.method == 'POST' &&
          request.url.path == '/api/payments/generate-add-card-link' &&
          request.headers['authorization'] == 'Bearer fixture-only') {
        linkRequests++;
        return link.future;
      }
      unknown.add('${request.method} ${request.url}');
      throw StateError('Unexpected card ownership request');
    });
    addTearDown(() => expect(unknown, isEmpty));
    addTearDown(() async {
      if (!link.isCompleted) link.complete(http.Response('{}', 503));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.binding.setSurfaceSize(null);
    });
    await http.runWithClient(() async {
      await _pumpPage(tester, ProfileCardsPage(openCardForm: (_) async {
        launches++;
        return true;
      }));
      await tester.tap(find.byKey(const ValueKey('add-card-button')));
      await tester.pump();
      expect(linkRequests, 1);
      await AuthService.saveToken('fixture-account-b');
      await AuthService.bindAuthenticatedIdentity('card-account-b');
      link.complete(http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'addCardLink': 'https://fixture-bank.example/account-a-only',
            },
          }),
          200));
      await tester.pumpAndSettle();
      expect(launches, 0);
      expect(find.byKey(const ValueKey('saved-card-account-a-card')),
          findsNothing);
    }, () => client);
  });

  testWidgets(
      'late prior-account payment completion stays durable without navigating the new account',
      (tester) async {
    await AuthService.bindAuthenticatedIdentity('payment-account-a');
    addTearDown(() => AuthService.bindAuthenticatedIdentity(null));
    const orderId = 'private-late-payment-ownership';
    final payment = Completer<http.Response>();
    final unknown = <String>[];
    var posts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/user/cards') {
        expect(request.url.queryParameters, {'source': 'halyk'});
        return request.headers['authorization'] == 'Bearer fixture-only'
            ? _response([_card('account-a-card')])
            : http.Response('unavailable', 503);
      }
      if (request.method == 'POST' &&
          request.url.path == '/api/orders/$orderId/pay' &&
          request.headers['authorization'] == 'Bearer fixture-only') {
        posts++;
        return payment.future;
      }
      unknown.add('${request.method} ${request.url}');
      throw StateError('Unexpected payment ownership request');
    });
    addTearDown(() => expect(unknown, isEmpty));
    addTearDown(() async {
      if (!payment.isCompleted) payment.complete(http.Response('{}', 503));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.binding.setSurfaceSize(null);
    });
    await http.runWithClient(() async {
      await _pumpPage(
          tester,
          const PaymentMethodPage(orderData: {
            'order_id': orderId,
            'payable_amount': 1200,
          }));
      await tester.tap(find.byKey(const ValueKey('pay-order-button')));
      await tester.pump();
      expect(posts, 1);
      await AuthService.saveToken('fixture-account-b');
      await AuthService.bindAuthenticatedIdentity('payment-account-b');
      payment.complete(http.Response(
          jsonEncode({
            'success': true,
            'data': {'payment_status': 'completed'},
          }),
          200));
      await tester.pumpAndSettle();
      expect(find.byType(PaymentSuccessPage), findsNothing);
      expect(
          find.byKey(const ValueKey('payment-payable-amount')), findsNothing);
      await AuthService.saveToken('fixture-only');
      await AuthService.bindAuthenticatedIdentity('payment-account-a');
      expect(
          await OrderPaymentGuard.read(orderId), OrderPaymentState.completed);
      expect(posts, 1);
    }, () => client);
  });
}
