import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:naliv_delivery/features/cart/ui/cart_page.dart';
import 'package:naliv_delivery/features/bonuses/ui/bonus_history_page.dart';
import 'package:naliv_delivery/features/bonuses/ui/bonus_how_it_works_page.dart';
import 'package:naliv_delivery/features/catalog/ui/supercategory_page.dart';
import 'package:naliv_delivery/core/destinations.dart';
import 'package:naliv_delivery/features/search/ui/search_page.dart';
import 'package:naliv_delivery/features/home/home_data_source.dart';
import 'package:naliv_delivery/features/favorites/ui/favorites_page.dart';
import 'package:naliv_delivery/features/home/age_confirmation_session.dart';
import 'package:naliv_delivery/features/home/home_screen.dart';
import 'package:naliv_delivery/features/orders/ui/orders_page.dart';
import 'package:naliv_delivery/features/profile/ui/profile_page.dart';
import 'package:naliv_delivery/features/home/home_view_data.dart';
import 'package:naliv_delivery/features/profile/profile_account.dart';
import 'package:naliv_delivery/features/certificates/ui/certificates_page.dart';
import 'package:naliv_delivery/pages/checkout_page.dart';
import 'package:naliv_delivery/features/faq/ui/faq_page.dart';
import 'package:naliv_delivery/pages/help_chat_page.dart';
import 'package:naliv_delivery/pages/order_detail_page.dart';
import 'package:naliv_delivery/pages/notification_settings_page.dart';
import 'package:naliv_delivery/features/notifications/ui/notification_history_page.dart';
import 'package:naliv_delivery/pages/profile_addresses_page.dart';
import 'package:naliv_delivery/pages/profile_cards_page.dart';
import 'package:naliv_delivery/pages/profile_setup_page.dart';
import 'package:naliv_delivery/ui/app_haptics.dart';
import 'package:naliv_delivery/utils/api.dart';
import 'package:naliv_delivery/utils/app_navigator.dart';
import 'package:naliv_delivery/pages/login_page.dart';
import 'package:naliv_delivery/pages/promotion_items_page.dart';
import 'package:naliv_delivery/features/home/ui/age_confirmation_dialog.dart';
import 'package:naliv_delivery/features/home/ui/home_store_sheet.dart';
import 'package:naliv_delivery/utils/business_provider.dart';
import 'package:naliv_delivery/utils/cart_provider.dart';
import 'package:naliv_delivery/services/auth_service.dart';
import 'package:naliv_delivery/services/notification_service.dart';
import 'package:naliv_delivery/widgets/app_loading_screen.dart';
import 'package:naliv_delivery/features/support/city_contacts.dart';
import 'package:naliv_delivery/features/support/ui/city_contacts_sheet.dart';
import 'package:naliv_delivery/services/onboarding_service.dart';

class AuthenticationWrapper extends StatefulWidget {
  final AppDestination? initialDestination;
  final Future<bool> Function(Uri)? contactLauncher;
  final AgeConfirmationSession? ageConfirmation;

  const AuthenticationWrapper({
    super.key,
    this.initialDestination,
    this.contactLauncher,
    this.ageConfirmation,
  });

  @override
  State<AuthenticationWrapper> createState() => _AuthenticationWrapperState();
}

class _AuthenticationWrapperState extends State<AuthenticationWrapper>
    with WidgetsBindingObserver {
  bool _isLoading = true;
  bool _isAuthenticated = false;
  Map<String, dynamic>? _userInfo;
  bool _businessLoaded = false;
  bool _requiresProfileSetup = false;
  bool _initialDestinationQueued = false;
  bool _homeEntryQueued = false;
  int? _navigationAuthRequest;
  late final AgeConfirmationSession _ageConfirmation;
  late final bool _ownsAgeConfirmation;
  Future<void>? _checkingAuth;
  String? _checkingAuthToken;
  int? _checkingCredentialRevision;
  late int _credentialRevision;
  AuthSession? _authenticatedSession;
  bool _observedEndingSession = false;
  int _authRequest = 0;
  int _homeRequest = 0;
  bool _selectingStore = false;

  @override
  void initState() {
    super.initState();
    final ageConfirmation =
        widget.ageConfirmation ?? context.read<AgeConfirmationSession?>();
    _ownsAgeConfirmation = ageConfirmation == null;
    _ageConfirmation = ageConfirmation ?? AgeConfirmationSession();
    _ageConfirmation.addListener(_ageConfirmationChanged);
    _credentialRevision = AuthService.credentialRevision;
    _observedEndingSession = AuthService.isEndingSession;
    AuthService.sessionRevision.addListener(_sessionChanged);
    AppNavigator.registerCartOpener(_openCartFromAnywhere);
    _checkAuth();
  }

  void _ageConfirmationChanged() => setState(() {});

  void _openCartFromAnywhere() {
    if (!mounted || !_ageConfirmation.isConfirmed) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    _openCart();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ageConfirmation.removeListener(_ageConfirmationChanged);
    if (_ownsAgeConfirmation) _ageConfirmation.dispose();
    AuthService.sessionRevision.removeListener(_sessionChanged);
    AppNavigator.unregisterCartOpener(_openCartFromAnywhere);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshOnReturn();
  }

  void _sessionChanged() {
    if (!mounted) return;
    final revision = AuthService.credentialRevision;
    final ending = AuthService.isEndingSession;
    final locallyEnded = _observedEndingSession && !ending;
    _observedEndingSession = ending;
    if (revision == _credentialRevision) {
      if (locallyEnded) _refreshOnReturn();
      return;
    }
    _credentialRevision = revision;
    _authRequest++;
    _checkingAuth = null;
    _authenticatedSession = null;
    _homeRequest++;
    setState(() {
      _userInfo = null;
      _isAuthenticated = false;
      _requiresProfileSetup = false;
      _homeData = null;
    });
    // The cleared home must be reloaded even while another page is on top
    // (an order or payment): coming back would otherwise find no data and no
    // load in flight, and show the loader forever.
    _checkAuth();
  }

  Future<void> _refreshOnReturn() async {
    if (!mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    await _checkAuth();
  }

  /// Bound on the session check. Without it a stalled `/auth/full-info` — a dead dev server, a
  /// captive network — keeps [_isLoading] true and the app never leaves its loader.
  static const Duration _authCheckTimeout = Duration(seconds: 10);

  Future<void> _checkAuth() async {
    final revision = AuthService.credentialRevision;
    final session = await AuthService.captureSession();
    final token = session?.token;
    if (!mounted ||
        AuthService.isEndingSession ||
        revision != AuthService.credentialRevision) {
      return;
    }
    if (_checkingAuth != null &&
        _checkingAuthToken == token &&
        _checkingCredentialRevision == revision) {
      return _checkingAuth;
    }
    final request = ++_authRequest;
    _checkingAuthToken = token;
    _checkingCredentialRevision = revision;
    final checking = _readAuth(request, token, revision, session);
    _checkingAuth = checking;
    try {
      await checking;
    } finally {
      // An older session must not release the current session's in-flight read.
      if (request == _authRequest) _checkingAuth = null;
    }
  }

  Future<void> _readAuth(
      int request, String? token, int revision, AuthSession? session) async {
    Map<String, dynamic>? userInfo;
    try {
      userInfo = token == null
          ? null
          : await ApiService.getFullInfo(credentialToken: token)
              .timeout(_authCheckTimeout);
    } on TimeoutException {
      debugPrint('Auth check timed out; continuing as a guest');
    } catch (e) {
      debugPrint('Error checking authentication: $e');
    }

    final currentToken = await ApiService.getAuthToken();
    if (!mounted ||
        request != _authRequest ||
        revision != AuthService.credentialRevision ||
        token != currentToken ||
        AuthService.isEndingSession) {
      return;
    }

    // An unavailable account read is not proof of an invalid token.
    if (userInfo != null) {
      await AuthService.refreshIdentity(verifiedInfo: userInfo);
    } else if (token == null) {
      await AuthService.bindAuthenticatedIdentity(null);
    }
    final refreshedToken = await ApiService.getAuthToken();
    if (!mounted ||
        request != _authRequest ||
        revision != AuthService.credentialRevision ||
        token != refreshedToken ||
        AuthService.isEndingSession) {
      return;
    }
    setState(() {
      _authenticatedSession = userInfo == null ? null : session;
      _userInfo = userInfo;
      _isAuthenticated = userInfo != null;
      _requiresProfileSetup = ProfileSetupPage.isRequiredFor(userInfo);
      _isLoading = false;
    });

    // The home screen is public — the design ships a signed-out variant of it — so it is loaded
    // whether or not there is a session. Loading it only for signed-in users left everyone else
    // staring at the loader, because [build] shows [AppLoadingScreen] while [_homeData] is null.
    if (mounted && revision == AuthService.credentialRevision) {
      await _loadHome();
    }
  }

  Future<void> _handleProfileSetupCompleted(
      Map<String, dynamic>? refreshedUserInfo) async {
    final session = _authenticatedSession;
    if (session == null || !session.isCurrent) return;
    final userInfo = refreshedUserInfo ??
        await ApiService.getFullInfo(credentialToken: session.token);
    if (!mounted || !session.isCurrent) return;
    if (userInfo != null) {
      await AuthService.refreshIdentity(verifiedInfo: userInfo);
    }
    if (!mounted || !session.isCurrent) return;
    setState(() {
      _userInfo = userInfo;
      _isAuthenticated = userInfo != null;
      _requiresProfileSetup = ProfileSetupPage.isRequiredFor(userInfo);
    });
    await _loadHome();
  }

  Map<String, dynamic>? _userMap(Map<String, dynamic>? userInfo) {
    final user = userInfo?['user'];
    if (user is Map<String, dynamic>) {
      return user;
    }
    if (user is Map) {
      return user.map((key, value) => MapEntry(key.toString(), value));
    }
    return null;
  }

  void _queueHomeEntry() {
    if (_homeEntryQueued) return;
    final hasInitialDestination =
        !_initialDestinationQueued && widget.initialDestination != null;
    if (_ageConfirmation.isConfirmed &&
        !hasInitialDestination &&
        _navigationAuthRequest == _authRequest) {
      return;
    }
    _homeEntryQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _homeEntryQueued = false;
      if (!mounted ||
          !_ageConfirmation.isReady ||
          _homeData == null ||
          (_isAuthenticated && _requiresProfileSetup) ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (!_ageConfirmation.isConfirmed) {
        unawaited(_ageConfirmation.requestConfirmation(
          (save) => showAgeConfirmationDialog(context, onConfirm: save),
        ));
        return;
      }
      final destination = widget.initialDestination;
      if (!_initialDestinationQueued && destination != null) {
        _initialDestinationQueued = true;
        if (destination != AppDestination.home) {
          unawaited(_navigate(destination));
          return; // Resume pending push when Home becomes the top route again.
        }
      }
      if (_navigationAuthRequest == _authRequest) return;
      _navigationAuthRequest = _authRequest;
      unawaited(NotificationService.instance
          .resumePendingNavigation(openDestination: _navigate));
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading || !_ageConfirmation.isReady) {
      return const AppLoadingScreen();
    }

    if (_isAuthenticated && _requiresProfileSetup) {
      final user = _userMap(_userInfo);
      return ProfileSetupPage(
        initialUser: user ?? <String, dynamic>{},
        onCompleted: _handleProfileSetupCompleted,
      );
    }

    final homeData = _homeData;
    if (homeData == null) {
      if (_homeError != null) {
        return AppLoadFailed(message: _homeError!, onRetry: _loadHome);
      }
      _healIfIdle();
      return const AppLoadingScreen();
    }

    if (ModalRoute.of(context)?.isCurrent == true) _queueHomeEntry();
    final blocked = !_ageConfirmation.isConfirmed;
    return PopScope<Object?>(
      canPop: !blocked,
      child: ExcludeSemantics(
        excluding: blocked,
        child: ExcludeFocus(
          excluding: blocked,
          child: IgnorePointer(
            ignoring: blocked,
            child: HomeScreen(
              data: homeData,
              onCart: _openCart,
              onSearch: _openSearch,
              onCallCenter: _callSupport,
              onStore: homeData.stores.isEmpty ? null : _selectStore,
              onPromo: _openPromotion,
              onActiveOrder: (order) => _push(OrderDetailPage(order: order.source)),
              onBonusHistory: () => _navigate(AppDestination.bonuses),
              onSignIn: _signIn,
              onNavigate: _navigate,
              onCategory: _openSupercategory,
            ),
          ),
        ),
      ),
    );
  }

  // Public home data and full-screen destinations share the frozen API.

  HomeViewData? _homeData;
  String? _homeError;

  /// Bound on the home fetch. It fans out to several endpoints at once, so without this a single
  /// stalled request left the app on its loader indefinitely — reported as "endless loading".
  static const Duration _homeLoadTimeout = Duration(seconds: 20);

  /// True while the latest [_loadHome] runs.
  bool _homeLoading = false;
  bool _healScheduled = false;

  /// The loader is only honest while something loads. A load that bailed out
  /// (its session changed under it) leaves no data and no error; start over
  /// once, after this frame, instead of showing the loader forever.
  void _healIfIdle() {
    if (_homeLoading || _checkingAuth != null || _healScheduled) return;
    _healScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _healScheduled = false;
      if (!mounted ||
          _homeData != null ||
          _homeError != null ||
          _homeLoading ||
          _checkingAuth != null ||
          AuthService.isEndingSession) {
        return;
      }
      _checkAuth();
    });
  }

  Future<void> _loadHome() async {
    if (!mounted) return;
    final request = ++_homeRequest;
    final revision = AuthService.credentialRevision;
    bool current() =>
        mounted &&
        request == _homeRequest &&
        revision == AuthService.credentialRevision &&
        !AuthService.isEndingSession;
    _homeLoading = true;
    setState(() => _homeError = null);
    try {
      final selected = context.read<BusinessProvider>();
      final cart = context.read<CartProvider>();
      await cart.ensureLoaded();
      if (!current()) return;
      if (!_businessLoaded) {
        await selected.loadSavedBusiness();
        if (!current()) return;
        _businessLoaded = true;
      }
      final hasCart = cart.hasActiveItems;
      final data = await HomeDataSource(
        session: _authenticatedSession,
        businessId: hasCart ? cart.businessId : selected.selectedBusinessId,
        allowDefaultBusiness: !hasCart,
        onBusinessSelected: (business) async {
          if (!current()) return false;
          final id = BusinessProvider.idOf(business);
          if (id == null || (cart.hasActiveItems && cart.businessId != id)) {
            return false;
          }
          final previous = selected.selectedBusiness;
          if (!await selected.setSelectedBusiness(business)) return false;
          if (!current()) return false;
          if (!await cart.bindBusiness(id)) {
            await selected.setSelectedBusiness(previous);
            return false;
          }
          if (!current()) return false;
          return true;
        },
      ).load().timeout(_homeLoadTimeout);
      if (!current()) return;
      setState(() => _homeData = data);
    } catch (e) {
      debugPrint('HomeDataSource failed: $e');
      if (!current()) return;
      setState(() => _homeError = 'Не удалось загрузить главную страницу');
    } finally {
      if (request == _homeRequest) {
        _homeLoading = false;
        // A load that bailed out leaves nothing to show; let build recover.
        if (mounted && _homeData == null && _homeError == null) {
          setState(() {});
        }
      }
    }
  }

  Future<void> _signIn({AppDestination? destination}) async {
    final authenticated = await _pushForResult<bool>(const LoginPage(
      startWithPhoneForm: true,
      completionMode: LoginCompletionMode.returnAuthenticated,
    ));
    if (!mounted || authenticated != true) return;
    await _checkAuth();
    if (mounted && destination != null) await _navigate(destination);
  }

  Future<T?> _pushForResult<T>(Widget page) =>
      Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

  Future<void> _callSupport() async {
    final data = _homeData;
    final cart = context.read<CartProvider>();
    final selected = context.read<BusinessProvider>();
    int? cityId;
    if (!cart.hasUnresolvedBusiness && !_selectingStore) {
      final storeId = cart.hasActiveItems
          ? cart.businessId
          : selected.selectedBusinessId ?? cart.businessId;
      if (storeId != null) {
        cityId = data?.stores.where((store) => store.id == storeId).firstOrNull?.cityId;
      } else {
        try {
          cityId = cityContactByName(
            await OnboardingService.getSelectedCity(),
          )?.id;
        } catch (_) {
          // An unreadable saved city is not a reason to suggest another city.
        }
      }
    }
    if (!mounted || !identical(data, _homeData)) return;
    await showCityContactsSheet(
      context,
      cityId: cityId,
      launch: widget.contactLauncher,
      onChat: () => _navigate(AppDestination.support),
    );
  }

  Future<void> _selectStore() async {
    final data = _homeData;
    if (_selectingStore || data == null || data.stores.isEmpty) return;
    final route = ModalRoute.of(context);
    final revision = AuthService.credentialRevision;
    bool currentSession() =>
        revision == AuthService.credentialRevision &&
        !AuthService.isEndingSession;
    bool canAccept() =>
        currentSession() &&
        route?.isCurrent == true &&
        identical(_homeData, data);

    final cart = context.read<CartProvider>();
    final selected = context.read<BusinessProvider>();
    _selectingStore = true;
    try {
      final palette = Theme.of(context).colorScheme;
      final store = await showModalBottomSheet<HomeStore>(
        context: context,
        isScrollControlled: true,
        backgroundColor: palette.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (_) => HomeStoreSheet(
          stores: data.stores,
          selectedId: cart.hasActiveItems ? cart.businessId : data.storeId,
        ),
      );
      if (!mounted || !canAccept() || store == null) return;
      final discardCart = cart.hasActiveItems;
      final currentId = discardCart ? cart.businessId : data.storeId;
      if (store.id == currentId) return;
      if (discardCart) {
        final discard = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Сменить магазин?'),
            content: const Text(
              'Товары относятся к исходному магазину: переносить их без пересчёта нельзя. Удалить текущую корзину и выбрать другой магазин?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Отмена'),
              ),
              TextButton(
                key: const ValueKey('confirm-store-change'),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Удалить корзину и сменить'),
              ),
            ],
          ),
        );
        if (!mounted || discard != true || !canAccept() ||
            cart.businessId != currentId) {
          return;
        }
      }
      final previous = selected.selectedBusiness;
      final saved = await selected.setSelectedBusiness({
        'id': store.id,
        'name': store.name,
        'address': store.address,
        if (store.city != null) '_cityName': store.city,
        if (store.cityId != null) 'city_id': store.cityId,
      });
      final cartSaved = saved &&
          (discardCart
              ? await cart.discardForBusiness(store.id)
              : await cart.bindBusiness(store.id));
      if (saved && !cartSaved) await selected.setSelectedBusiness(previous);
      if (!mounted || !currentSession()) return;
      if (!cartSaved) {
        if (route?.isCurrent == true) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content:
                  Text('Не удалось сохранить магазин. Корзина не изменена.'),
            ),
          );
        }
        return;
      }
      final changed = canAccept() &&
          selected.selectedBusinessId == store.id &&
          cart.businessId == store.id;
      setState(() => _homeData = null);
      if (changed &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        AppHaptics.selectionConfirmed();
      }
      await _loadHome();
    } finally {
      _selectingStore = false;
    }
  }

  void _openPromotion(HomeBanner banner) {
    final promotionId = banner.promotionId;
    final storeId = _homeData?.storeId;
    if (promotionId == null || storeId == null) return;
    _push(PromotionItemsPage(
      promotionId: promotionId,
      promotionName: banner.title,
      businessId: storeId,
      onCart: _openCart,
    ));
  }

  Future<void> _push(Widget page) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => page),
    );
    if (mounted) await _refreshOnReturn();
  }

  Future<void> _navigate(AppDestination destination) async {
    if (!mounted || !_ageConfirmation.isConfirmed) return;
    if (!_isAuthenticated &&
        (destination == AppDestination.favorites ||
            destination == AppDestination.orders ||
            destination == AppDestination.bonuses ||
            destination == AppDestination.notificationHistory ||
            destination == AppDestination.cards ||
            destination == AppDestination.addresses ||
            destination == AppDestination.certificates)) {
      await _signIn(destination: destination);
      return;
    }
    final storeId = _homeData?.storeId ?? 0;
    switch (destination) {
      case AppDestination.home:
        break; // already on the root screen
      case AppDestination.cart:
        _openCart();
      case AppDestination.favorites:
        await _push(FavoritesPage(
          businessId: storeId,
          onCart: () => _openCart(),
        ));
      case AppDestination.notifications:
        await _push(const NotificationSettingsPage());
      case AppDestination.notificationHistory:
        await _push(NotificationHistoryPage(
          onSettings: () => _navigate(AppDestination.notifications),
        ));
      case AppDestination.profile:
        await _push(
          ProfilePage(
            loadAccount: _loadProfileAccount,
            onSignIn: _signIn,
            onNavigate: _navigate,
            onLogout: _logout,
            onContacts: _callSupport,
          ),
        );
      case AppDestination.orders:
        await _push(OrdersPage(
          businessId: _homeData?.storeId,
          onCart: _openCart,
        ));
      case AppDestination.bonuses:
        await _push(BonusHistoryPage(
          onHowItWorks: _openHowBonusesWork,
          onCart: _openCart,
        ));
      case AppDestination.certificates:
        await _push(CertificatesPage(
          onCart: _openCart,
        ));
      case AppDestination.addresses:
        await _push(const ProfileAddressesPage());
      case AppDestination.cards:
        await _push(const ProfileCardsPage());
      case AppDestination.faq:
        await _push(const FaqPage());
      case AppDestination.support:
        await _push(const HelpChatPage(entryPoint: 'profile'));
    }
  }

  Future<ProfileAccount?> _loadProfileAccount() async {
    if (!_isAuthenticated) return null;
    final session = await AuthService.captureSession();
    if (session == null || !session.isCurrent) return null;
    final info = await ApiService.getFullInfo(credentialToken: session.token)
        .timeout(_authCheckTimeout);
    if (!mounted || !session.isCurrent) return null;
    if (info == null) throw StateError('Could not load account');
    final account = ProfileAccount.fromJson(info);
    setState(() => _userInfo = info);
    return account;
  }

  /// The cart this screen opened, while it is in the stack.
  Route<void>? _cartRoute;

  /// Opens the store-scoped cart. If that cart is already open under the
  /// current screen (cart → product → cart button), it goes back to it instead
  /// of stacking a second cart.
  void _openCart() {
    final open = _cartRoute;
    if (open != null && open.isActive) {
      Navigator.of(context).popUntil((route) => route == open);
      return;
    }
    final data = _homeData;
    final route = MaterialPageRoute<void>(
      builder: (_) => CartPage(
        businessId: data?.storeId,
        address: data?.storeAddress,
        onCheckout:
            data?.storeId == null ? null : () => _push(const CheckoutPage()),
        onCatalog: () => Navigator.of(context).maybePop(),
      ),
    );
    _cartRoute = route;
    Navigator.of(context).push<void>(route).then((_) {
      if (identical(_cartRoute, route)) _cartRoute = null;
      if (mounted) _refreshOnReturn();
    });
  }

  /// The redesigned search screen, scoped to the store the home screen is showing.
  void _openSearch() {
    if (_homeData?.storeId == null) {
      _selectStore();
      return;
    }
    _push(SearchPage(
      businessId: _homeData?.storeId,
      onCart: () => _openCart(),
    ));
  }

  /// Home tiles and the promo card open the supercategory screen.
  void _openSupercategory(HomeCategory category) {
    final storeId = _homeData?.storeId;
    if (storeId == null) {
      _selectStore();
      return;
    }
    _push(SupercategoryPage(
      supercategoryId: category.id,
      businessId: storeId,
      title: category.title,
      onSearch: _openSearch,
      onCart: () => _openCart(),
    ));
  }

  Future<void> _openHowBonusesWork() =>
      _push(BonusHowItWorksPage(onOpenFaq: () => _push(const FaqPage())));

  Future<void> _logout() async {
    try {
      await AuthService.clearToken();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось выйти из аккаунта')),
      );
      return;
    }
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      _isAuthenticated = false;
      _userInfo = null;
      _homeData = null;
    });
    await _loadHome();
  }
}

/// Minimal failure state for the home screen. Not a designed screen: the design defines
/// "could not load" only for FAQ, so this stays deliberately plain until that is specified.
class AppLoadFailed extends StatelessWidget {
  const AppLoadFailed({required this.message, this.onRetry, super.key});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: onRetry, child: const Text('Повторить')),
            ],
          ),
        ),
      ),
    );
  }
}
