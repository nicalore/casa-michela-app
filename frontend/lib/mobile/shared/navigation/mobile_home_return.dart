import 'package:flutter/widgets.dart';

// The home page last in view: the system back from a section brings the home back on it.
class MobileHomeReturn
{
  int _page = 0;
  bool _back = false;

  // The next home opens on the page last seen, not on the first.
  void comeBack() => _back = true;

  // Another role's home: its pages are not these.
  void forget()
  {
    _page = 0;
    _back = false;
  }

  int _start()
  {
    final int page = _back ? _page : 0;

    _back = false;
    _page = page;

    return page;
  }

  void _seen(PageController controller)
  {
    if (controller.hasClients && controller.position.haveDimensions)
    {
      _page = controller.page!.round();
    }
  }
}

class MobileHomeReturnScope extends InheritedWidget
{
  final MobileHomeReturn memory;

  const MobileHomeReturnScope({super.key, required this.memory, required super.child});

  static MobileHomeReturn? maybeOf(BuildContext context)
  {
    return context.getInheritedWidgetOfExactType<MobileHomeReturnScope>()?.memory;
  }

  @override
  bool updateShouldNotify(MobileHomeReturnScope oldWidget) => memory != oldWidget.memory;
}

// The home's page controller, opening where the system back should find it.
PageController mobileHomePageController(BuildContext context)
{
  final MobileHomeReturn? memory = MobileHomeReturnScope.maybeOf(context);

  if (memory == null)
  {
    return PageController();
  }

  final PageController controller = PageController(initialPage: memory._start());

  controller.addListener(() => memory._seen(controller));

  return controller;
}
