part of '../timeline_chrome.dart';

class TimelineHourGutter extends StatelessWidget {
  const TimelineHourGutter({
    super.key,
    required this.hourHeight,
    required this.width,
  });

  final double hourHeight;
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      height: 24 * hourHeight,
      // Labels are centred on their hour line. The view insets the whole
      // grid by timelineHourLabelCenterOffset, so 00:00 clears the all-day
      // strip without changing the spacing between adjacent hour labels.
      child: Stack(
        // The centred 00:00 label sits 7dp above the gutter's top edge; the
        // view's grid inset keeps it below the all-day strip, so it must not
        // be clipped here.
        clipBehavior: Clip.none,
        children: [
          for (var h = 0; h < 24; h++)
            Positioned(
              top: timelineHourLabelTop(h, hourHeight),
              left: 0,
              right: 4,
              // Both edges pin the width so FittedBox can scale the label
              // down at large text instead of spilling left past the gutter.
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  '${h.toString().padLeft(2, '0')}:00',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
