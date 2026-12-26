/* Full-screen input target in the disposable VM. No command interpreter. */
#include <gtk/gtk.h>
#include <stdio.h>

static gboolean clicked(GtkWidget *widget, GdkEventButton *event, gpointer data) {
    if (event->button == 1)
        puts("click");
    return TRUE;
}

static gboolean typed(GtkWidget *widget, GdkEventKey *event, gpointer data) {
    if (event->keyval >= GDK_KEY_a && event->keyval <= GDK_KEY_z)
        printf("key %c\n", event->keyval);
    return TRUE;
}

int main(int argc, char **argv) {
    setbuf(stdout, NULL);
    gtk_init(&argc, &argv);
    GtkWidget *window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
    gtk_widget_add_events(window, GDK_BUTTON_PRESS_MASK | GDK_KEY_PRESS_MASK);
    g_signal_connect(window, "button-press-event", G_CALLBACK(clicked), NULL);
    g_signal_connect(window, "key-press-event", G_CALLBACK(typed), NULL);
    gtk_window_fullscreen(GTK_WINDOW(window));
    gtk_widget_show_all(window);
    puts("ready");
    gtk_main();
    return 0;
}
