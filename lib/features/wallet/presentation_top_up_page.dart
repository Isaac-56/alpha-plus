import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

class DriverTopUpPage extends StatefulWidget {
  const DriverTopUpPage({super.key});

  @override
  State<DriverTopUpPage> createState() => _DriverTopUpPageState();
}

class _DriverTopUpPageState extends State<DriverTopUpPage> {
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  final _functions = FirebaseFunctions.instanceFor(region: 'africa-south1');
  Uint8List? _proof;
  bool _busy = false;
  bool _loading = true;
  String? _error;
  String? _message;
  List<Map<String, dynamic>> _requests = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final result = await _functions.httpsCallable('listDriverTopUps').call();
      if (!mounted) return;
      final data = Map<String, dynamic>.from(result.data as Map);
      setState(() {
        _requests = (data['requests'] as List? ?? [])
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();
      });
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() => _error = error.message ?? 'Unable to load requests.');
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to load requests.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pick() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final image = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 85,
      );
      if (image == null || !mounted) return;
      if (await image.length() > 2 * 1024 * 1024) {
        if (mounted) setState(() => _error = 'Choose a JPEG or PNG smaller than 2 MB.');
        return;
      }
      final bytes = await image.readAsBytes();
      if (mounted) setState(() => _proof = bytes);
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to open the payment image.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    if (_busy) return;
    final amount = int.tryParse(_amount.text.trim());
    final reference = _reference.text.trim();
    final proof = _proof;
    if (amount == null || amount <= 0 || reference.length < 3 || proof == null) {
      setState(() => _error = 'Enter the amount, payment reference and receipt image.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() { _busy = true; _error = null; _message = null; });
    try {
      final result = await _functions.httpsCallable('submitDriverTopUp').call({
        'amount': amount,
        'paymentReference': reference,
        'proof': base64Encode(proof),
      });
      if (!mounted) return;
      final data = Map<String, dynamic>.from(result.data as Map);
      setState(() {
        _amount.clear();
        _reference.clear();
        _proof = null;
        _message = 'Payment request: ${data['status']}. Credit is added only after approval.';
      });
      await _refresh();
    } on FirebaseFunctionsException catch (error) {
      if (mounted) setState(() => _error = error.message ?? 'Unable to submit the payment.');
    } catch (_) {
      if (mounted) setState(() => _error = 'Unable to submit the payment. Retry with the same reference.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final proof = _proof;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Wallet top-up')),
        body: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text('Submit payment proof', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text('If you have already paid through an authorized Alpha payment channel, submit the receipt for review. You can also recharge at the Alpha office.'),
            const SizedBox(height: 20),
            TextField(controller: _amount, enabled: !_busy, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Amount (SSP)')),
            const SizedBox(height: 12),
            TextField(controller: _reference, enabled: !_busy, maxLength: 80, decoration: const InputDecoration(labelText: 'Payment reference')),
            if (proof != null) Image.memory(proof, height: 180, fit: BoxFit.contain, cacheHeight: 360),
            OutlinedButton.icon(onPressed: _busy ? null : _pick, icon: const Icon(Icons.receipt_long), label: Text(proof == null ? 'Choose receipt image' : 'Change receipt image')),
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            if (_message != null) Text(_message!),
            const SizedBox(height: 12),
            FilledButton(onPressed: _busy ? null : _submit, child: Text(_busy ? 'Processing…' : 'Submit for review')),
            const SizedBox(height: 28),
            Row(children: [
              Expanded(child: Text('Payment requests', style: Theme.of(context).textTheme.titleMedium)),
              IconButton(onPressed: _loading || _busy ? null : _refresh, icon: const Icon(Icons.refresh), tooltip: 'Refresh requests'),
            ]),
            if (_loading) const LinearProgressIndicator(),
            if (!_loading && _requests.isEmpty) const Text('No payment requests yet.'),
            for (final item in _requests)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${item['amount']} SSP · ${item['status']}'),
                subtitle: Text('${item['paymentReference']}${(item['rejectionReason'] as String? ?? '').isEmpty ? '' : '\n${item['rejectionReason']}'}'),
              ),
          ],
        ),
      ),
    );
  }
}
