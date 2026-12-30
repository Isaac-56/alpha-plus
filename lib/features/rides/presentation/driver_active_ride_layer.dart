import '../../../receipts/trip_completion_sheet.dart';
import '../../../core/widgets/visible_clock.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_colors.dart';
import '../../../services/ride_photo_provider.dart';
import '../../../core/widgets/alpha_components.dart';
import '../data/driver_active_ride_service.dart';
import '../../dashboard/data/driver_presence_service.dart';

class DriverActiveRideScope extends InheritedWidget {
  const DriverActiveRideScope({
    required super.child,
    this.active = true,
    super.key,
  });

  final bool active;

  static bool isActive(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<DriverActiveRideScope>()
          ?.active ??
      false;

  @override
  bool updateShouldNotify(DriverActiveRideScope oldWidget) =>
      active != oldWidget.active;
}

class DriverActiveRideLayer extends StatefulWidget {
  const DriverActiveRideLayer({
    required this.driverId,
    required this.child,
    this.service,
    super.key,
  });

  final String driverId;
  final Widget child;
  final DriverActiveRideService? service;

  @override
  State<DriverActiveRideLayer> createState() => _DriverActiveRideLayerState();
}

class _DriverActiveRideLayerState extends State<DriverActiveRideLayer> {
  DriverActiveRideService? _service;
  String? _busyRideId;
  final Map<String, Future<String?>> _passengerPhotos =
      <String, Future<String?>>{};
  String? _errorMessage;

  DriverActiveRideService get _rides =>
      _service ??= widget.service ?? DriverActiveRideService.instance;

  String? _trackingRideId;
  late Stream<String?> _activeRideIds;
  String? _watchedRideId;
  Stream<DriverActiveRide?>? _rideUpdates;

  @override
  void initState() {
    super.initState();
    _activeRideIds = _rides.watchActiveRideId(widget.driverId);
  }

  @override
  void didUpdateWidget(covariant DriverActiveRideLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.driverId != widget.driverId ||
        oldWidget.service != widget.service) {
      _service = widget.service;
      _passengerPhotos.clear();
      _activeRideIds = _rides.watchActiveRideId(widget.driverId);
      _watchedRideId = null;
      _rideUpdates = null;
    }
  }

  void _syncProgressTracking(DriverActiveRide ride) {
    final String? nextTrackingId = ride.status == 'in_progress'
        ? ride.rideId
        : null;
    if (_trackingRideId == nextTrackingId) return;
    final String? previousTrackingId = _trackingRideId;
    _trackingRideId = nextTrackingId;
    if (nextTrackingId != null) {
      unawaited(_rides.startProgressTracking(nextTrackingId));
    } else if (previousTrackingId != null) {
      unawaited(_rides.stopProgressTracking(previousTrackingId));
    }
  }

  @override
  void dispose() {
    final String? trackingRideId = _trackingRideId;
    if (trackingRideId != null) {
      unawaited(_rides.stopProgressTracking(trackingRideId));
    }
    super.dispose();
  }

  Future<void> _advance(DriverActiveRide ride) async {
    final String? nextStatus = ride.nextStatus;
    if (nextStatus == null || _busyRideId != null) return;

    if (nextStatus == 'completed') {
      final bool? confirmed = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        enableDrag: false,
        showDragHandle: false,
        backgroundColor: Theme.of(context).colorScheme.surface,
        constraints: const BoxConstraints(maxWidth: 560),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        clipBehavior: Clip.antiAlias,
        builder: (_) => const _EndTripConfirmationSheet(),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() {
      _busyRideId = ride.rideId;
      _errorMessage = null;
    });

    try {
      await _rides.advanceRide(rideId: ride.rideId, status: nextStatus);
      if (nextStatus == 'completed') {
        unawaited(DriverPresenceService.instance.refreshAvailability().catchError((Object error) {
          debugPrint('Unable to refresh post-trip availability: $error');
        }));
      }
      if (nextStatus == 'completed' && mounted) {
        final Map<String, dynamic>? receipt = _rides.completionForRide(
          ride.rideId,
        );
        if (receipt != null && receipt['finalFare'] is num) {
          final total = (receipt['finalFare'] as num).round();
          String money(Object? value) => TripCompletionSheet.amount(
            value is num ? value : 0, ride.currencyCode);
          await showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            isDismissible: false,
            enableDrag: false,
            backgroundColor: Colors.transparent,
            builder: (sheetContext) => TripCompletionSheet(
              rideId: ride.rideId,
              total: total,
              currency: ride.currencyCode,
              subtitle: 'Great work. Your trip summary is ready.',
              onDone: () => Navigator.pop(sheetContext),
              details: [
                if (receipt['actualDistanceMeters'] is num)
                  ('Distance travelled', '${((receipt['actualDistanceMeters'] as num) / 1000).toStringAsFixed(2)} km'),
                ('Payment method', ride.paymentMethod == 'cash' ? 'Cash' : ride.paymentMethod),
                ('Waiting charge', money(receipt['waitingCharge'])),
                ('Alpha fee', money(receipt['platformFee'])),
                ('Your earnings', money(receipt['driverNetFare'])),
              ],
            ),
          );
        }
      }
    } on DriverRideLifecycleException catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } on Object {
      if (mounted) {
        setState(
          () => _errorMessage = 'The ride could not be updated. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busyRideId = null);
    }
  }

  Future<void> _toggleWaiting(DriverActiveRide ride) async {
    if (ride.status != 'in_progress' || _busyRideId != null) return;

    if (!ride.isWaiting) {
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (BuildContext context) {
          return AlertDialog(
            title: const Text('Start customer waiting?'),
            content: Text(
              'Use this only when the passenger asks you to stop. Normal traffic and red lights must not be recorded as customer waiting. '
              '${ride.waitingGraceSeconds > 0 ? '${(ride.waitingGraceSeconds / 60).ceil()} minutes are free, then ' : ''}'
              '${ride.waitingRatePerMinute} ${ride.currencyCode}/min applies.',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Start waiting'),
              ),
            ],
          );
        },
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() {
      _busyRideId = ride.rideId;
      _errorMessage = null;
    });

    try {
      await _rides.setCustomerWaiting(
        rideId: ride.rideId,
        isWaiting: !ride.isWaiting,
      );
    } on DriverRideLifecycleException catch (error) {
      if (mounted) setState(() => _errorMessage = error.message);
    } on Object {
      if (mounted) {
        setState(
          () => _errorMessage = 'Waiting could not be updated. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busyRideId = null);
    }
  }

  Future<void> _callCustomerPhone(DriverActiveRide ride) async {
    if (ride.customerPhone.isEmpty) return;

    final Uri phoneUri = Uri(scheme: 'tel', path: ride.customerPhone);
    try {
      final bool opened = await launchUrl(phoneUri);
      if (opened || !mounted) return;
    } on Object {
      if (!mounted) return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('The phone dialer could not be opened.')),
      );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<String?>(
      stream: _activeRideIds,
      builder: (BuildContext context, AsyncSnapshot<String?> activeSnapshot) {
        final String? rideId = activeSnapshot.data;

        if (_watchedRideId != rideId) {
          _passengerPhotos.clear();
          _watchedRideId = rideId;
          _rideUpdates = rideId == null ? null : _rides.watchRide(rideId);
        }
        return StreamBuilder<DriverActiveRide?>(
          stream: _rideUpdates,
          builder: (BuildContext context, AsyncSnapshot<DriverActiveRide?> rideSnapshot) {
            final DriverActiveRide? ride = rideSnapshot.data;
            // A temporary listener error or reconnection is not a trip end.
            // Retain captured fixes and continue GPS sampling during outages.
            if (activeSnapshot.hasError || rideSnapshot.hasError ||
                activeSnapshot.connectionState == ConnectionState.waiting ||
                (rideId != null && rideSnapshot.connectionState == ConnectionState.waiting && ride == null)) {
              return Stack(fit: StackFit.expand, children: <Widget>[widget.child]);
            }
            if (rideId == null ||
                ride == null ||
                ride.rideId != rideId ||
                !ride.isActive) {
              if (_trackingRideId != null) {
                final String trackingRideId = _trackingRideId!;
                _trackingRideId = null;
                unawaited(_rides.stopProgressTracking(trackingRideId));
              }
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[widget.child],
              );
            }

            _syncProgressTracking(ride);

            final bool busy = _busyRideId == ride.rideId;
            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                widget.child,
                Align(
                  alignment: Alignment.bottomCenter,
                  child: SafeArea(
                    top: false,
                    minimum: const EdgeInsets.fromLTRB(16, 16, 16, 88),
                    child: Material(
                      key: const Key('activeDriverRideCard'),
                      color: Theme.of(context).colorScheme.surface,
                      elevation: 18,
                      shadowColor: Colors.black45,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(AppSpacing.sheetRadius),
                        bottom: Radius.circular(AppSpacing.cardRadius),
                      ),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.sizeOf(context).height * 0.72,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Flexible(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  10,
                                  16,
                                  16,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: <Widget>[
                                    const AlphaSheetHandle(),
                                    const SizedBox(height: 16),
                                    AlphaFlowHeader(
                                      title: ride.statusLabel,
                                      subtitle: _rideName(ride.rideOptionId),
                                      compact: true,
                                      leading: Container(
                                        width: 48,
                                        height: 48,
                                        decoration: const BoxDecoration(
                                          color: AppColors.primary,
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.navigation_rounded,
                                          color: AppColors.ink,
                                        ),
                                      ),
                                      trailing: AlphaStatusPill(
                                        label: ride.isWaiting
                                            ? 'Waiting'
                                            : 'Live',
                                        icon: ride.isWaiting
                                            ? Icons.timer_outlined
                                            : Icons.circle,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: <Widget>[
                                        AlphaMetricChip(
                                          icon: _rideIcon(ride.rideOptionId),
                                          label: _rideName(ride.rideOptionId),
                                        ),
                                        AlphaMetricChip(
                                          icon: Icons.payments_outlined,
                                          label:
                                              '${_formatAmount(ride.fareAt(DateTime.now()))} ${ride.currencyCode}',
                                          emphasized: true,
                                        ),
                                        AlphaMetricChip(
                                          icon: Icons
                                              .account_balance_wallet_outlined,
                                          label: ride.paymentMethod == 'cash'
                                              ? 'Cash'
                                              : ride.paymentMethod,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    AlphaRouteRow(
                                      icon: Icons.my_location_rounded,
                                      label: 'Pickup',
                                      value: ride.pickupAddress,
                                    ),
                                    const SizedBox(height: 8),
                                    AlphaRouteRow(
                                      icon: Icons.flag_rounded,
                                      label: 'Destination',
                                      value: ride.destinationAddress,
                                    ),
                                    if (ride.customerPhone.isNotEmpty ||
                                        !ride.isPhoneBooking) ...<Widget>[
                                      const SizedBox(height: 12),
                                      _PassengerContact(
                                        key: ValueKey<String>(ride.rideId),
                                        reloadPhoto: () => _rides.getAssignedPassengerPhoto(ride.rideId),
                                        photo: _passengerPhotos.putIfAbsent(
                                          ride.rideId,
                                          () =>
                                              _rides.getAssignedPassengerPhoto(
                                                ride.rideId,
                                              ),
                                        ),
                                        ride: ride,
                                        onCall: () => _callCustomerPhone(ride),
                                      ),
                                    ],
                                    const SizedBox(height: 12),
                                    Text(
                                      '${_formatAmount(ride.fareAt(DateTime.now()))} ${ride.currencyCode}',
                                      key: const Key('activeRideFare'),
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineMedium,
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: <Widget>[
                                        const Icon(
                                          Icons.payments_outlined,
                                          size: 18,
                                          color: AppColors.primary,
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          ride.paymentMethod == 'cash'
                                              ? 'Cash payment'
                                              : ride.paymentMethod,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (ride.status ==
                                        'in_progress') ...<Widget>[
                                      const SizedBox(height: 12),
                                      _DriverWaitingStatus(ride: ride),
                                    ],
                                    if (_errorMessage != null) ...<Widget>[
                                      const SizedBox(height: 10),
                                      Text(
                                        _errorMessage!,
                                        key: const Key('activeDriverRideError'),
                                        style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  const SizedBox(height: 16),
                                  if (ride.status == 'in_progress') ...<Widget>[
                                    SizedBox(
                                      height: 48,
                                      child: OutlinedButton.icon(
                                        key: const Key('toggleCustomerWaiting'),
                                        onPressed: busy
                                            ? null
                                            : () => _toggleWaiting(ride),
                                        icon: Icon(
                                          ride.isWaiting
                                              ? Icons.play_arrow_rounded
                                              : Icons.timer_outlined,
                                        ),
                                        label: Text(
                                          ride.isWaiting
                                              ? 'End wait and resume'
                                              : 'Start customer wait',
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                  ],
                                  SizedBox(
                                    height: AppSpacing.actionHeight,
                                    child: ElevatedButton(
                                      key: const Key('advanceDriverRide'),
                                      onPressed: busy
                                          ? null
                                          : () => _advance(ride),
                                      child: busy
                                          ? const SizedBox.square(
                                              dimension: 20,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2.3,
                                              ),
                                            )
                                          : Text(ride.actionLabel),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  static String _rideName(String rideOptionId) {
    return switch (rideOptionId) {
      'boda' => 'Boda',
      'rickshaw' => 'Rickshaw',
      'standard' => 'Alpha Standard',
      _ => rideOptionId,
    };
  }

  static String _formatAmount(int amount) {
    final String digits = amount.abs().toString();
    final StringBuffer formatted = StringBuffer();
    for (int index = 0; index < digits.length; index++) {
      if (index > 0 && (digits.length - index) % 3 == 0) {
        formatted.write(',');
      }
      formatted.write(digits[index]);
    }
    return amount < 0 ? '-$formatted' : formatted.toString();
  }

  static IconData _rideIcon(String rideOptionId) => switch (rideOptionId) {
    'boda' => Icons.two_wheeler_rounded,
    'rickshaw' => Icons.electric_rickshaw_rounded,
    _ => Icons.local_taxi_rounded,
  };
}

class _EndTripConfirmationSheet extends StatelessWidget {
  const _EndTripConfirmationSheet();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;

    Widget detail(IconData icon, String title, String description) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 23, color: colors.onSurface),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.primary,
                ),
                child: const Icon(
                  Icons.flag_rounded,
                  size: 32,
                  color: AppColors.ink,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'End this trip here?',
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: colors.onSurface,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Confirm only when the passenger has reached their drop-off point.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Column(
                children: <Widget>[
                  detail(
                    Icons.location_on_outlined,
                    'Drop-off location',
                    'Your current location will be saved as the actual drop-off point.',
                  ),
                  const SizedBox(height: 12),
                  Divider(height: 1, color: colors.outlineVariant),
                  const SizedBox(height: 12),
                  detail(
                    Icons.receipt_long_outlined,
                    'Final fare',
                    'Calculated from the distance travelled and any customer waiting charge.',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.ink,
                minimumSize: const Size.fromHeight(AppSpacing.actionHeight),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                ),
                textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              child: const Text('End trip here', textAlign: TextAlign.center),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.onSurface,
                minimumSize: const Size.fromHeight(AppSpacing.actionHeight),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                side: BorderSide(color: colors.outlineVariant),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppSpacing.controlRadius),
                ),
                textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              child: const Text('Continue trip', textAlign: TextAlign.center),
            ),
          ],
        ),
      ),
    );
  }
}

class _PassengerContact extends StatefulWidget {
  const _PassengerContact({
    required this.ride,
    required this.onCall,
    required this.photo,
    required this.reloadPhoto,
    super.key,
  });

  final Future<String?> photo;
  final Future<String?> Function() reloadPhoto;
  final DriverActiveRide ride;
  final VoidCallback onCall;

  @override
  State<_PassengerContact> createState() => _PassengerContactState();
}

class _PassengerContactState extends State<_PassengerContact> {
  Timer? _retry;
  int _attempt = 0;
  String? _photo;
  DriverActiveRide get ride => widget.ride;
  VoidCallback get onCall => widget.onCall;

  @override
  void initState() {
    super.initState();
    _load(initial: widget.photo);
  }

  Future<void> _load({Future<String?>? initial}) async {
    _attempt++;
    String? photo;
    try { photo = await (initial ?? widget.reloadPhoto()); }
    on Object { /* Keep the fallback until a bounded retry succeeds. */ }
    if (!mounted) return;
    if (photo?.isNotEmpty == true) {
      setState(() => _photo = photo);
    } else if (_attempt < 3) {
      _retry = Timer(Duration(seconds: 2 * _attempt), _load);
    }
  }

  @override
  void dispose() {
    _retry?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _buildContact(context, _photo ?? ride.customerPhotoUrl);

  Widget _buildContact(BuildContext context, String photoUrl) {
    final ImageProvider<Object>? avatar = ridePhotoProvider(photoUrl);
    final ThemeData theme = Theme.of(context);
    final Color surface = theme.colorScheme.surface;
    final Color border = theme.dividerColor;
    final String contactTitle = ride.isPhoneBooking
        ? 'Phone booking customer'
        : (ride.customerName.isEmpty ? 'Passenger' : ride.customerName);

    return Container(
      key: const Key('passengerContact'),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              CircleAvatar(
                radius: 20,
                backgroundColor: AppColors.primary.withValues(alpha: 0.18),
                foregroundColor: theme.colorScheme.onSurface,
                foregroundImage: avatar,
                onForegroundImageError: avatar == null
                    ? null
                    : (Object error, StackTrace? stack) {},
                child: Icon(
                  ride.isPhoneBooking
                      ? Icons.support_agent_rounded
                      : Icons.person_rounded,
                  size: 21,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      contactTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Call when you arrive at the pickup point',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Semantics(
            button: true,
            excludeSemantics: true,
            label: 'Call passenger $contactTitle at ${ride.customerPhone}',
            child: Material(
              color: AppColors.primary.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const Key('callPassenger'),
                onTap: ride.customerPhone.isEmpty ? null : onCall,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: <Widget>[
                      const CircleAvatar(
                        radius: 17,
                        backgroundColor: AppColors.primary,
                        foregroundColor: AppColors.ink,
                        child: Icon(Icons.call_rounded, size: 18),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'Call passenger',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              ride.customerPhone,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.arrow_forward_ios_rounded, size: 15),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (ride.customerNote.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              'Note: ${ride.customerNote}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ],
        ],
      ),
    );
  }
}

class _DriverWaitingStatus extends StatelessWidget {
  const _DriverWaitingStatus({required this.ride});

  final DriverActiveRide ride;

  @override
  Widget build(BuildContext context) {
    if (!ride.isWaiting) {
      final String waitingPolicy = ride.waitingGraceSeconds > 0
          ? 'Customer waiting: first ${(ride.waitingGraceSeconds / 60).ceil()} minutes free, then ${ride.waitingRatePerMinute} ${ride.currencyCode}/min.'
          : 'Customer waiting: ${ride.waitingRatePerMinute} ${ride.currencyCode}/min begins immediately.';
      return Text(waitingPolicy, style: Theme.of(context).textTheme.bodySmall);
    }

    return VisibleClock(
      builder: (BuildContext context, DateTime now) {
        final int totalSeconds = ride.waitingSecondsAt(now);
        final int activeSeconds = ride.waitingStartedAt == null
            ? 0
            : now
                  .difference(ride.waitingStartedAt!)
                  .inSeconds
                  .clamp(0, 4 * 60 * 60)
                  .toInt();
        final int freeRemaining = (ride.waitingGraceSeconds - activeSeconds)
            .clamp(0, 999999)
            .toInt();
        final int charge = ride.waitingChargeAt(now);

        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: AppColors.primary.withValues(alpha: 0.55),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Waiting ${_clock(totalSeconds)}',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 3),
              Text(
                freeRemaining > 0
                    ? '${_clock(freeRemaining)} free waiting remains'
                    : '$charge ${ride.currencyCode} waiting added so far',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        );
      },
    );
  }

  static String _clock(int totalSeconds) {
    final int safeSeconds = totalSeconds < 0 ? 0 : totalSeconds;
    final int minutes = safeSeconds ~/ 60;
    final int seconds = safeSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}



