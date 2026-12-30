            void Log(string s)=>File.AppendAllText("trace.txt",s+"\n");
            int failures=0;
            void Check(bool value,string msg){if(!value){Log("FAIL "+msg);failures++;}}
            string Name(DependencyObject b)=>System.Windows.Automation.AutomationProperties.GetName(b);
            string ContentText(TextBlock t)=>new System.Windows.Documents.TextRange(t.ContentStart,t.ContentEnd).Text;
            IEnumerable<DependencyObject> All(DependencyObject obj){
                yield return obj;
                foreach(var child in LogicalTreeHelper.GetChildren(obj).OfType<DependencyObject>())
                    foreach(var v in All(child))yield return v;
            }
            Rect Box(FrameworkElement el,FrameworkElement? root=null)=>el.TransformToAncestor(root??shell).TransformBounds(new Rect(el.RenderSize));
            void Snap(string name,FrameworkElement? el=null){
                el??=shell;if(el is Panel p)p.Background=Paper;el.UpdateLayout();
                var bmp=new System.Windows.Media.Imaging.RenderTargetBitmap((int)el.ActualWidth,(int)el.ActualHeight,96,96,PixelFormats.Pbgra32);
                bmp.Render(el);var png=new System.Windows.Media.Imaging.PngBitmapEncoder();
                png.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(bmp));
                using var dest=File.Create(name+".png");png.Save(dest);
            }
            async Task Resize(int w,double scale=1,int height=700){
                shell.Width=w;shell.Height=height;
                fixtureScale=scale;ApplyAppearance();await Task.Delay(210);shell.UpdateLayout();
            }
            void Add(string title,string date){
                var parsed=ParseCapture(title,date);
                Accept(Call(new {op="save",task=parsed}));
            }
            Add("Review proposal at 11:30pm 45m",DayKey(DateTime.Today.AddDays(-1)));
            Add("Prepare an agenda for the design review 45m",Today);
            Add("Collect samples 15m","");
            Add("Confirm venue with the team","");
            Add("Book the train 15m",DayKey(DateTime.Today.AddDays(1)));
            Add("Call the team",DayKey(DateTime.Today.AddDays(10)));
            await Resize(750);
            var selectedNav=All(sidebar).OfType<Button>().Single(b=>Name(b).StartsWith("Open Today"));
            var hover=(Border)selectedNav.Template.FindName("Feedback",selectedNav);
            var focus=(Border)selectedNav.Template.FindName("Focus",selectedNav);
            void Hover(bool on)=>selectedNav.RaiseEvent(new MouseEventArgs(Mouse.PrimaryDevice,Environment.TickCount){RoutedEvent=on?Mouse.MouseEnterEvent:Mouse.MouseLeaveEvent});
            captureTitle.Focus();Hover(true);await Task.Delay(200);Snap("selected-hover");Log($"hover {hover.Opacity}, ring {focus.Opacity}");
            Check(hover.Opacity>.08&&focus.Opacity==0,"hover");
            Hover(false);selectedNav.Focus();await Task.Delay(190);Snap("selected-focus");Log($"focused {hover.Opacity}, ring {focus.Opacity}");
            Check(hover.Opacity<.01&&focus.Opacity>.7,"focus");
            Keyboard.ClearFocus();
            async Task Dest(string key){
                await Task.Delay(220);Snap(key);
                var h=placeholder!;var shortcut=All(capturePanel).OfType<TextBlock>().Single(b=>b.Text=="Ctrl+K");
                Log($"{key}: {h.Text} {Box(h)}, shortcut {shortcut.Visibility}, header {Box(header)}, viewport {Box(viewport)}");
                Check(h.IsVisible&&h.Text==Name(captureTitle)&&h.TextTrimming==TextTrimming.None&&(!shortcut.IsVisible||Box(h).Right+7<=Box(shortcut).Left),key+" destination");
                Check(!shortcut.IsVisible || h.ActualHeight<1.6*h.FontSize,key+" shortcut on wrapped hint");
                Check(All(header).OfType<Button>().Where(b=>b.IsVisible).All(b=>b.ActualWidth>=44&&b.ActualHeight>=44&&Box(b).Right<=shell.ActualWidth+1),key+" targets");
            }
            await Resize(564,2.25,644);await Dest("featured-225");
            Check(All(header).OfType<TextBlock>().Any(t=>t.Text.Contains("\u00a0")&&t.ActualHeight<1.6*t.FontSize),"short date");
            viewport.ScrollToEnd();await Task.Delay(180);Snap("featured-225-end");
            Navigate(Page.Inbox);await Dest("inbox-225");
            Navigate(Page.Upcoming);await Dest("upcoming-225");
            SelectDay(DateTime.Today.AddDays(10));await Dest("selected-225");
            SelectDay(DateTime.Today.AddDays(1));await Dest("tomorrow-225");
            Navigate(Page.Today);await Resize(740);captureTitle.Text="Draft";captureTitle.Clear();await Dest("featured");
            Navigate(Page.Inbox);await Dest("inbox");
            Navigate(Page.Progress);await Task.Delay(250);Snap("progress");
            Navigate(Page.Today);
            _=Dispatcher.InvokeAsync(async ()=>{
                await Task.Delay(340);var win=OwnedWindows.OfType<Window>().Single(w=>w.IsVisible);
                Snap("suggestions",(FrameworkElement)win.Content);win.Close();
            });
            Suggestions();
            var item=state!["tasks"]!.AsArray().OfType<JsonNode>().Single(v=>v["title"]!.ToString().StartsWith("Review"));
            Accept(Call(new{op="start",target=item["id"],version=item["version"],minutes=60,today=Today}));
            await Task.Delay(230);
            Button RowPhase()=>All(rows).OfType<Planner.Components.TimerDisclosure>().Single();
            Button ScheduleAction()=>All(rows).OfType<Button>().Single(b=>Name(b).StartsWith("Move to today:"));
            var a=RowPhase();a.Focus();Snap("active-keyboard");
            Log(Name(a)+" player "+ContentText(clock));
            Check(Name(a).EndsWith("Starting focus")&&ContentText(clock).StartsWith("Focus in"),"preparation");
            var initial=Box(a);var agendaMove=Box(ScheduleAction());
            // Exercise fixed, reproducible phase boundaries in real WPF using
            // copies of the native engine session. Never change the host clock.
            void PhaseFixture(int seconds=3600,bool paused=true,bool rest=false,bool count=false,bool prep=false,bool retained=false,bool notes=false){
                var next=state!.DeepClone();next["serial"]=(long)state["serial"]!+1;
                var s=next["session"]!;
                var now=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()+(long)next["offset"]!;
                s["preparing"]=prep;s["resting"]=rest;s["pause"]=paused?now:null;
                s["start"]=prep?now+5000:now-(count?seconds*1000L:rest||seconds==86400?0:1200000L);
                s["end"]=now+seconds*1000L;s["countUp"]=count;
                s["remainingFocus"]=rest&&!retained?15:0;s["keepOpen"]=true;
                var task=next["tasks"]!.AsArray().OfType<JsonNode>().Single(t=>t["id"]!.ToString()==s["task"]!.ToString());
                task["resumeNote"]=notes?"Check the final cost estimates before sharing the proposal.":"";
                task["subtasks"]=notes?JsonNode.Parse("""[{"title":"Review the budget with the team","done":false}]"""):new JsonArray();
                Accept(next);UpdateClock();
            }
            PhaseFixture(paused:false,rest:true,prep:true);await Task.Delay(280);Snap("starting-break");
            Check(Name(RowPhase()).EndsWith("Starting break")&&ContentText(clock).StartsWith("Break in")&&Box(RowPhase())==initial&&Box(ScheduleAction())==agendaMove,"break prep");
            Log(Name(RowPhase())+" player "+ContentText(clock));
            PhaseFixture();await Task.Delay(310);
            var sizes=new Dictionary<int,double>();
            foreach(var w in new[]{699,700,735,740,746,747,900}){
                await Resize(w);Snap($"overnight-{w}");
                var meta=All(taskButtons[0]).OfType<TextBlock>().Single(t=>ContentText(t).Contains("Yesterday"));
                var move=ScheduleAction();var txt=ContentText(meta);
                sizes[w]=Box(taskButtons[0]).Height;
                Log($"width {w} overnight {txt} {Box(meta)} move {Box(move)} phase {Box(RowPhase())} edit height {sizes[w]}");
                Check(txt.Contains("next\u00a0day")&&meta.ActualHeight<=19&&Box(RowPhase()).Left-Box(move).Right>=11.9,"overnight "+w);
            }
            Check(sizes[746]==sizes[747],"747 reflow");
            var captionThreshold=0;
            for(int w=780;w<=830;w++){
                shell.Width=w;shell.UpdateLayout();
                var meta=All(taskButtons[0]).OfType<TextBlock>().Single(t=>ContentText(t).Contains("Yesterday"));
                Check(meta.ActualHeight<=19,"caption reflow "+w);
                if(ScheduleAction().ActualWidth>50&&captionThreshold==0){
                    captionThreshold=w;Log($"caption first visible {w} text {Box(meta)} schedule {Box(ScheduleAction())}");Snap("schedule-threshold");
                }
            }
            Check(captionThreshold>780,"caption measurement");
            async Task Clocks(string key){
                await Task.Delay(290);
                foreach(int w in new[]{610,746,747}){
                    await Resize(w);var visible=ContentText(clock);
                    var sample=new TextBlock{FontFamily=clock.FontFamily,FontSize=clock.FontSize};
                    System.Windows.Documents.Typography.SetNumeralAlignment(sample,FontNumeralAlignment.Tabular);
                    foreach(var run in clock.Inlines.OfType<System.Windows.Documents.Run>())sample.Inlines.Add(new System.Windows.Documents.Run(run.Text){FontSize=run.FontSize});
                    sample.Measure(new Size(double.PositiveInfinity,double.PositiveInfinity));
                    var primary=All(timerRow).OfType<Button>().First(b=>Name(b) is "Pause" or "Resume");
                    Snap($"{key}-{viewport.ActualWidth}");
                    Log($"{key}: {visible} needs {sample.DesiredSize.Width} available {clock.ActualWidth}, {Name(primary)} {Box(primary)}, width {viewport.ActualWidth}");
                    Check(sample.DesiredSize.Width+1<=Box(primary).Left-Box(clock).Left-(w==747?9:7)&&primary.ActualHeight>=44&&clockDigits.Text.Length>0,"clock "+key+" "+w);
                    Check(clock.FontSize==(w==747?21:18),"clock mode "+key+" "+w);
                    if(key=="hour")Check(clockDigits.Text=="1:00:00"&&Name(primary)=="Resume","hour resume "+w);
                }
            }
            await Clocks("hour");PhaseFixture(86400);await Clocks("maximum");
            PhaseFixture(300,rest:true);await Clocks("paused-break");
            PhaseFixture(86400,paused:false,count:true);await Clocks("count-up");
            PhaseFixture(86400,count:true);await Clocks("count-up-paused");
            PhaseFixture(3600,paused:false);await Task.Delay(320);
            Log($"progress before reversal {miniProgress?.ScaleX}");
            Check(miniProgress?.ScaleX is >.2 and <.4,"partial progress");
            PhaseFixture();await Task.Delay(90);var color=phaseInk.Color;Snap("phase-mid");
            PhaseFixture(paused:false);Log($"phase interruption {color} -> {phaseInk.Color}");
            Check(color==phaseInk.Color&&color!=Accent.Color&&color!=Paused.Color,"intermediate phase");
            await Task.Delay(300);
            Expand();var sheet=overlay!;var slide=(TranslateTransform)((UIElement)sheet.Content).RenderTransform;
            await Task.Delay(85);double y=slide.Y,opacity=sheet.Opacity;var partial=focusProgress!.ScaleX;
            Snap("reversal-before",sheet);sheet.Close();Snap("reversal-after",sheet);
            Log($"reverse Y {y}->{slide.Y}, opacity {opacity}->{sheet.Opacity}, progress {partial}->{focusProgress?.ScaleX}");
            Check(y>0&&y<sheet.ActualHeight&&Math.Abs(y-slide.Y)<.001&&opacity==sheet.Opacity&&partial>.2&&partial<.4,"reversal");
            await Task.Delay(330);
            fixtureMotion=false;PhaseFixture();await Task.Delay(140);Expand();overlay!.UpdateLayout();Snap("reduced",overlay);
            Check(phaseInk.Color==Paused.Color&&overlay.Opacity==1&&((TranslateTransform)((UIElement)overlay.Content).RenderTransform).Y==0,"reduced");
            ToggleTime();overlay.UpdateLayout();Snap("hidden-immediate",overlay);
            Check(largeClock!.Text==""&&focusProgress==null,"expanded privacy");
            overlay.Close();shell.UpdateLayout();Snap("hidden-plan");
            Check(clockDigits.Text==""&&miniProgress==null,"compact privacy");
            Log($"reduced: immediate open, hidden clock '{clockDigits.Text}', no progress {miniProgress==null}");
            ToggleTime();fixtureMotion=true;
            await Resize(564,2.25,644);Snap("narrow-focus");
            PhaseFixture(86400,paused:false,count:true);await Task.Delay(320);Snap("narrow-count-up");
            Log($"225% starting at 24h count-up {Box(clock)}, {ContentText(clock)}");
            Check(Box(clock).Right<Box(timerRow).Right&&clock.ActualWidth>=366,"narrow count-up");
            await Resize(730,2.25);
            PhaseFixture(paused:false,notes:true);await Task.Delay(300);Expand();await Task.Delay(400);
            var points=new Dictionary<string,Rect>();var ends=new Dictionary<string,Rect>();
            async Task Expanded(string id){
                await Task.Delay(340);var win=overlay!;
                var primary=All(win).OfType<Button>().Single(b=>Name(b) is "Pause" or "Resume");
                var secondary=All(win).OfType<Button>().Single(b=>Name(b) is "Finish task" or "Skip break");
                var view=All(win).OfType<ScrollViewer>().First();
                var p=points[id]=Box(primary,win);var q=ends[id]=Box(secondary,win);
                Log($"{id} {Name(primary)} {p} {Name(secondary)} {q} scroll {view.ScrollableHeight}");
                Snap("expanded-"+id,win);
                Check(q.Right<=win.ActualWidth&&p.Left>=0&&p.Bottom<=win.ActualHeight&&Box(largeClock!,win).Bottom<p.Top,"expanded bounds "+id);
                Check(view.ScrollableHeight==0,"expanded sample visible "+id);
                Check(All(win).OfType<Button>().Where(b=>b.IsVisible).All(b=>Box(b,win).Bottom<=win.ActualHeight+1&&Box(b,win).Right<=win.ActualWidth+1&&b.ActualHeight>=44),"expanded actions "+id);
                if(view.ScrollableHeight>0){view.ScrollToEnd();await Task.Delay(140);Snap("expanded-"+id+"-end",win);}
            }
            await Expanded("focus");PhaseFixture(notes:true);await Expanded("paused");
            PhaseFixture(300,paused:false,rest:true,retained:true);await Expanded("break");
            Check(All(overlay!).OfType<Button>().Any(b=>Name(b)==FocusPlan.ContinueTask),"continue");
            PhaseFixture(300,rest:true,retained:true);await Expanded("break-paused");
            foreach(var set in new[]{points,ends})foreach(var r in set.Values)
                Check((r.TopLeft-set["focus"].TopLeft).Length<=1&&(r.BottomRight-set["focus"].BottomRight).Length<=1,"expanded anchor "+r);
            overlay!.Close();await Task.Delay(320);
            Log($"completed {failures} failures");
            if(failures>0)throw new Exception("Review trace failures");
