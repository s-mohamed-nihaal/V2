import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'razorpay_service.dart';

class PaymentService {
  final RazorpayService _razorpay = getRazorpayService();

  Function(String paymentId, String orderId)? _onExternalSuccess;
  Function(String message)? _onExternalError;

  String? _selectedType;
  String? _selectedItemId;

  // Prevent duplicate handling of the same checkout callback.
  bool _isVerifyingPayment = false;

  void init({
    Function(String paymentId, String orderId)? onSuccess,
    Function(String message)? onFailure,
  }) {
    _onExternalSuccess = onSuccess;
    _onExternalError = onFailure;

    _razorpay.onSuccess = (paymentId, orderId, signature) {
      _handlePaymentSuccess(paymentId, orderId, signature);
    };

    _razorpay.onError = _handlePaymentError;
    _razorpay.init();
  }

  Future<void> purchaseSubject({
    required String subjectId,
    required String subjectName,
    required double amount,
    required String userEmail,
    required String userName,
  }) async {
    _setPurchaseDetails(
      name: subjectName,
      amount: amount,
      type: 'subject',
      itemId: subjectId,
    );

    await _createOrderAndPay(
      amount: amount,
      type: 'subject',
      itemId: subjectId,
      description: 'Unlock Subject: $subjectName',
      userEmail: userEmail,
      userName: userName,
    );
  }

  Future<void> purchaseBundle({
    required String bundleId,
    required String bundleName,
    required double amount,
    required String userEmail,
    required String userName,
    // bundleTitle is the exact course title in the DB (e.g. 'First Year Combo Package').
    // When bundleId is an empty string (orElse fallback), the Edge Function uses
    // bundleTitle to do a title-based lookup instead.
    String? bundleTitle,
  }) async {
    // Use bundleTitle if bundleId is empty (DB row not found by title match in UI)
    final effectiveItemId = bundleId.trim().isNotEmpty ? bundleId : (bundleTitle ?? bundleName);

    _setPurchaseDetails(
      name: bundleName,
      amount: amount,
      type: 'bundle',
      itemId: effectiveItemId,
    );

    await _createOrderAndPay(
      amount: amount,
      type: 'bundle',
      itemId: effectiveItemId,
      bundleTitle: bundleTitle ?? bundleName,
      description: 'Bundle: $bundleName',
      userEmail: userEmail,
      userName: userName,
    );
  }

  void _setPurchaseDetails({
    required String name,
    required double amount,
    required String type,
    required String itemId,
  }) {
    if (!amount.isFinite || amount <= 0) {
      throw ArgumentError('Invalid payment amount.');
    }

    if (itemId.trim().isEmpty) {
      throw ArgumentError('Invalid purchase item.');
    }

    _selectedType = type;
    _selectedItemId = itemId;
  }

  Future<void> _createOrderAndPay({
    required double amount,
    required String type,
    required String itemId,
    required String description,
    required String userEmail,
    required String userName,
    // bundleTitle: optional bundle title for title-based server-side lookup
    String? bundleTitle,
  }) async {
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;

      if (user == null) {
        throw Exception('Please sign in before making a purchase.');
      }

      // If a captured payment already exists for this item, settle it
      // instead of asking the user to pay again.
      final recoveredId = await _recoverCapturedPayment(type, itemId);
      if (recoveredId != null) {
        _onExternalSuccess?.call(recoveredId['paymentId']!, recoveredId['orderId']!);
        return;
      }

      debugPrint('Creating Razorpay order: type=$type, itemId=$itemId');

      // The server derives the price from the courses table.
      // Do NOT send a client-supplied amount; the server ignores it.
      // bundleTitle is sent when itemId may be empty (orElse fallback) so the
      // server can resolve the bundle by title instead of UUID.
      final body = <String, dynamic>{
        'currency': 'INR',
        'type': type,
        'itemId': itemId,
        'receipt': 'rcpt_${DateTime.now().millisecondsSinceEpoch}',
      };
      if (bundleTitle != null && bundleTitle.trim().isNotEmpty) {
        body['bundleTitle'] = bundleTitle.trim();
      }

      final response = await client.functions.invoke(
        'create-razorpay-order',
        body: body,
      );

      final data = response.data;

      if (data is! Map ||
          data['id'] is! String ||
          (data['id'] as String).isEmpty) {
        final message = data is Map && data['error'] != null
            ? data['error'].toString()
            : 'Unable to create the payment order.';

        throw Exception(message);
      }

      final orderId = data['id'] as String;

      // The server is the authoritative price source (courses.price → paise).
      // Accept whatever the server returned; do not assert against a client value.
      final returnedAmount = data['amount'];
      if (returnedAmount is! num || returnedAmount <= 0) {
        throw Exception('The order amount returned by the server is invalid. Please try again.');
      }
      final serverAmountPaise = returnedAmount.toInt();

      debugPrint('Order created: $orderId, amount: ₹${serverAmountPaise / 100}');

      await _razorpay.openCheckout(
        amountInPaise: serverAmountPaise,
        name: 'Unani Academy',
        description: description.length > 255
            ? description.substring(0, 255)
            : description,
        email: userEmail,
        contact: '',
        orderId: orderId,
      );
    } catch (e, stackTrace) {
      debugPrint('Payment order error: $e');
      debugPrintStack(stackTrace: stackTrace);
      _onExternalError?.call(e.toString());
      rethrow;
    }
  }

  Future<void> _handlePaymentSuccess(
    String paymentId,
    String orderId,
    String signature,
  ) async {
    if (_isVerifyingPayment) return;
    _isVerifyingPayment = true;

    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;

      if (user == null) {
        throw Exception('Your session has expired. Please sign in again.');
      }

      if (paymentId.isEmpty || orderId.isEmpty || signature.isEmpty) {
        throw Exception('Payment verification details are incomplete.');
      }

      if (_selectedType == null || _selectedItemId == null) {
        throw Exception('The purchase details could not be identified.');
      }

      debugPrint('Requesting server-side payment verification.');

      // The backend must verify the signature, confirm the payment,
      // validate the order and price, and create the purchase record.
      // Flutter must not insert directly into the purchases table.
      Map? data;
      for (var attempt = 0; attempt < 4; attempt++) {
        final response = await client.functions.invoke(
          'verify-razorpay-payment',
          body: {
            'paymentId': paymentId,
            'orderId': orderId,
            'signature': signature,
            'type': _selectedType,
            'itemId': _selectedItemId,
          },
        );
        data = response.data is Map ? response.data as Map : null;
        // Capture can lag the checkout callback; retry while pending.
        if (data?['pending'] != true) break;
        await Future.delayed(const Duration(seconds: 3));
      }

      if (data == null || data['verified'] != true) {
        if (data?['pending'] == true) {
          _onExternalError?.call(
            'Payment received and awaiting confirmation. '
            'Do not pay again; reopen this screen in a minute.',
          );
          return;
        }
        throw Exception(data?['error']?.toString() ?? 'Payment could not be verified.');
      }

      debugPrint('Payment verified by server: $paymentId');

      _onExternalSuccess?.call(paymentId, orderId);
    } catch (e, stackTrace) {
      debugPrint('Payment verification error: $e');
      debugPrintStack(stackTrace: stackTrace);

      _onExternalError?.call(
        'Payment verification is pending or failed. '
        'If money was deducted, do not pay again; contact support.',
      );
    } finally {
      _isVerifyingPayment = false;
    }
  }

  /// Asks the server whether a captured payment already exists for this
  /// user+item. Returns {paymentId, orderId} if it was settled, else null.
  Future<Map<String, String>?> _recoverCapturedPayment(
    String type,
    String itemId,
  ) async {
    try {
      final res = await Supabase.instance.client.functions.invoke(
        'verify-razorpay-payment',
        body: {'recover': true, 'type': type, 'itemId': itemId},
      );
      final d = res.data;
      if (d is Map && d['verified'] == true) {
        return {
          'paymentId': d['paymentId'].toString(),
          'orderId': d['orderId'].toString(),
        };
      }
    } catch (e) {
      debugPrint('Payment recovery check skipped: $e');
    }
    return null;
  }

  void _handlePaymentError(String message) {
    debugPrint('Razorpay payment error: $message');
    _onExternalError?.call(message);
  }

  void dispose() {
    _razorpay.dispose();
  }
}
