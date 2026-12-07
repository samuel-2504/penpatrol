String scheduleIntensityLabel(double intensity) {
  const lowIntensity = 35 / 90 * 100;
  const highIntensity = 75 / 90 * 100;

  return (intensity - lowIntensity).abs() <= (intensity - highIntensity).abs()
      ? 'Low'
      : 'High';
}

String formatScheduleIntensity(String text) {
  return text.replaceAllMapped(
    RegExp(r'(\d+(?:\.\d+)?)%\s*intensity', caseSensitive: false),
    (match) {
      final intensity = double.tryParse(match.group(1)!);
      if (intensity == null) return match.group(0)!;
      return '${scheduleIntensityLabel(intensity).toLowerCase()} intensity';
    },
  );
}
