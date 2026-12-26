import 'package:flutter/foundation.dart';

/// Buying is offered on the web only. Google Play does not allow digital
/// content to be sold in the Android app through Razorpay alone, so the
/// mobile app shows no prices, buy buttons or payment prompts.
const bool canPurchase = kIsWeb;
