import 'package:material_ui/material_ui.dart';

import 'api_client.dart';
import 'models.dart';
import 'theme.dart';
import 'token_store.dart';

/// One app shell for all three roles: same sign-in, same theme, and a home
/// screen that shows what that role needs from the backend.
class MohallaApp extends StatelessWidget {
  const MohallaApp({super.key, required this.role});

  final UserRole role;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: role.appTitle,
      debugShowCheckedModeBanner: false,
      theme: buildMohallaTheme(),
      home: SessionGate(role: role),
    );
  }
}

/// Restores a saved session if there is one, otherwise shows sign-in.
class SessionGate extends StatefulWidget {
  const SessionGate({super.key, required this.role});

  final UserRole role;

  @override
  State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  final ApiClient _api = ApiClient();
  final TokenStore _store = TokenStore();

  bool _loading = true;
  AppUser? _user;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    final token = await _store.read();
    if (token != null) {
      _api.setToken(token);
      try {
        final user = await _api.me();
        if (!mounted) return;
        setState(() {
          _user = user;
          _loading = false;
        });
        return;
      } on ApiException {
        // Expired or rejected token: fall through to sign-in.
        await _store.clear();
        _api.setToken(null);
      }
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _onSignedIn(AuthResult result) async {
    await _store.write(result.token);
    if (!mounted) return;
    setState(() => _user = result.user);
  }

  Future<void> _signOut() async {
    try {
      await _api.logout();
    } on ApiException {
      // Signing out locally is enough if the network is down.
    }
    await _store.clear();
    _api.setToken(null);
    if (!mounted) return;
    setState(() => _user = null);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final user = _user;
    if (user == null) {
      return AuthScreen(role: widget.role, api: _api, onSignedIn: _onSignedIn);
    }
    return HomeScreen(role: widget.role, api: _api, user: user, onSignOut: _signOut);
  }
}

class AuthScreen extends StatefulWidget {
  const AuthScreen({
    super.key,
    required this.role,
    required this.api,
    required this.onSignedIn,
  });

  final UserRole role;
  final ApiClient api;
  final Future<void> Function(AuthResult) onSignedIn;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _shopName = TextEditingController();
  final _address = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();

  bool _registering = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _shopName.dispose();
    _address.dispose();
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  String get _roleWord => switch (widget.role) {
        UserRole.shop => 'shop',
        UserRole.rider => 'rider',
        UserRole.customer => 'customer',
      };

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final AuthResult result;
      if (_registering) {
        result = await widget.api.register(
          role: widget.role,
          name: _name.text.trim(),
          phone: _phone.text.trim(),
          password: _password.text,
          shopName: _shopName.text.trim(),
          address: _address.text.trim(),
        );
      } else {
        result = await widget.api.login(
          phone: _phone.text.trim(),
          password: _password.text,
        );
      }
      if (!mounted) return;
      await widget.onSignedIn(result);
    } on ApiException catch (err) {
      if (!mounted) return;
      setState(() => _error = err.message);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isShop = widget.role == UserRole.shop;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 8),
                    const BrandMark(),
                    const SizedBox(height: 18),
                    Text(
                      _registering
                          ? 'Create your $_roleWord account'
                          : 'Sign in as a $_roleWord',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: kInk),
                    ),
                    const SizedBox(height: 22),
                    if (_registering) ...[
                      TextFormField(
                        controller: _name,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'Your name'),
                        validator: (value) =>
                            (value == null || value.trim().length < 2) ? 'Enter your name' : null,
                      ),
                      const SizedBox(height: 12),
                      if (isShop) ...[
                        TextFormField(
                          controller: _shopName,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(labelText: 'Shop name'),
                          validator: (value) =>
                              (value == null || value.trim().length < 2) ? 'Enter the shop name' : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _address,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(labelText: 'Shop address (optional)'),
                        ),
                        const SizedBox(height: 12),
                      ],
                    ],
                    TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(labelText: 'Phone number'),
                      validator: (value) {
                        final digits = (value ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                        if (digits.length < 10) {
                          return 'Enter a 10-digit phone number';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _password,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Password'),
                      validator: (value) {
                        if (value == null || value.length < 8) {
                          return 'At least 8 characters';
                        }
                        return null;
                      },
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Text(
                        _error!,
                        style: const TextStyle(color: kMaroon, fontWeight: FontWeight.w600),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy
                          ? const SizedBox(
                              height: 22,
                              width: 22,
                              child: CircularProgressIndicator(strokeWidth: 2.4, color: kCream),
                            )
                          : Text(_registering ? 'Create account' : 'Sign in'),
                    ),
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                                _registering = !_registering;
                                _error = null;
                              }),
                      child: Text(
                        _registering
                            ? 'I already have an account'
                            : 'New here? Create an account',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 74,
          height: 74,
          decoration: BoxDecoration(
            color: kMaroon,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: kGold, width: 2),
          ),
          alignment: Alignment.center,
          child: const Text(
            'M',
            style: TextStyle(color: kCream, fontSize: 38, fontWeight: FontWeight.w800),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'MOHALLA',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: 3, color: kMaroon),
        ),
      ],
    );
  }
}

/// Home screen: a different list per role, all of it read from the backend.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.role,
    required this.api,
    required this.user,
    required this.onSignOut,
  });

  final UserRole role;
  final ApiClient api;
  final AppUser user;
  final Future<void> Function() onSignOut;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _loading = true;
  String? _error;
  List<Product> _products = const [];
  List<ShopSummary> _shops = const [];
  List<DeliveryOrder> _deliveries = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      switch (widget.role) {
        case UserRole.shop:
          _products = await widget.api.shopProducts();
        case UserRole.customer:
          _shops = await widget.api.shops();
        case UserRole.rider:
          _deliveries = await widget.api.deliveries();
      }
    } on ApiException catch (err) {
      _error = err.message;
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  String get _subtitle => switch (widget.role) {
        UserRole.shop => 'Your items',
        UserRole.customer => 'Shops in your mohalla',
        UserRole.rider => 'Deliveries waiting',
      };

  Future<void> _addProduct() async {
    final nameController = TextEditingController();
    final priceController = TextEditingController();
    final stockController = TextEditingController(text: '0');
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Add an item'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(labelText: 'Item name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: priceController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Price in ₹'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: stockController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Stock'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved != true) return;

    final name = nameController.text.trim();
    final rupees = double.tryParse(priceController.text.trim());
    final stock = int.tryParse(stockController.text.trim()) ?? 0;
    if (name.isEmpty || rupees == null || rupees < 0) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter an item name and a price.')),
      );
      return;
    }
    try {
      await widget.api.addProduct(
        name: name,
        pricePaise: (rupees * 100).round(),
        stock: stock < 0 ? 0 : stock,
      );
      await _load();
    } on ApiException catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err.message)));
    }
  }

  Future<void> _openShop(ShopSummary shop) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ShopCatalogScreen(api: widget.api, shop: shop),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.role.appTitle),
        actions: [
          IconButton(
            tooltip: 'Sign out',
            onPressed: widget.onSignOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      floatingActionButton: widget.role == UserRole.shop
          ? FloatingActionButton.extended(
              onPressed: _addProduct,
              icon: const Icon(Icons.add),
              label: const Text('Add item'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            Text(
              widget.user.displayName,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: kMaroon),
            ),
            const SizedBox(height: 2),
            Text(
              '${_subtitle} · ${widget.user.phone}',
              style: const TextStyle(color: kInk, fontSize: 13),
            ),
            const SizedBox(height: 14),
            const Divider(),
            const SizedBox(height: 6),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              _ErrorBox(message: _error!, onRetry: _load)
            else
              ..._body(),
          ],
        ),
      ),
    );
  }

  List<Widget> _body() {
    switch (widget.role) {
      case UserRole.shop:
        if (_products.isEmpty) {
          return const [_EmptyBox('No items yet. Tap "Add item" to list your first one.')];
        }
        return _products
            .map((product) => _RowTile(
                  title: product.name,
                  subtitle: 'Stock ${product.stock}',
                  trailing: product.priceLabel,
                ))
            .toList();
      case UserRole.customer:
        if (_shops.isEmpty) {
          return const [_EmptyBox('No shop has registered yet. Pull down to refresh.')];
        }
        return _shops
            .map((shop) => _RowTile(
                  title: shop.shopName,
                  subtitle: '${shop.productCount} items · ${shop.address ?? shop.ownerName}',
                  onTap: () => _openShop(shop),
                ))
            .toList();
      case UserRole.rider:
        if (_deliveries.isEmpty) {
          return const [_EmptyBox('No deliveries waiting right now. Pull down to refresh.')];
        }
        return _deliveries
            .map((order) => _RowTile(
                  title: 'Order #${order.id} · ${order.shopName}',
                  subtitle: 'For ${order.customerName} · ${order.status}',
                  trailing: order.totalLabel,
                ))
            .toList();
    }
  }
}

class ShopCatalogScreen extends StatefulWidget {
  const ShopCatalogScreen({super.key, required this.api, required this.shop});

  final ApiClient api;
  final ShopSummary shop;

  @override
  State<ShopCatalogScreen> createState() => _ShopCatalogScreenState();
}

class _ShopCatalogScreenState extends State<ShopCatalogScreen> {
  bool _loading = true;
  String? _error;
  List<Product> _products = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _products = await widget.api.catalog(widget.shop.id);
    } on ApiException catch (err) {
      _error = err.message;
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.shop.shopName)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            _ErrorBox(message: _error!, onRetry: _load)
          else if (_products.isEmpty)
            const _EmptyBox('This shop has not listed any items yet.')
          else
            ..._products.map(
              (product) => _RowTile(
                title: product.name,
                subtitle: 'Stock ${product.stock}',
                trailing: product.priceLabel,
              ),
            ),
        ],
      ),
    );
  }
}

class _RowTile extends StatelessWidget {
  const _RowTile({
    required this.title,
    required this.subtitle,
    this.trailing,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final String? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        onTap: onTap,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(subtitle),
        trailing: trailing == null
            ? (onTap == null ? null : const Icon(Icons.chevron_right))
            : Text(
                trailing!,
                style: const TextStyle(fontWeight: FontWeight.w700, color: kMaroon),
              ),
      ),
    );
  }
}

class _EmptyBox extends StatelessWidget {
  const _EmptyBox(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 26),
      decoration: BoxDecoration(
        color: kCreamDeep,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(message, textAlign: TextAlign.center, style: const TextStyle(color: kInk)),
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: kCreamDeep,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(message, style: const TextStyle(color: kMaroon)),
        ),
        const SizedBox(height: 10),
        OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
      ],
    );
  }
}
