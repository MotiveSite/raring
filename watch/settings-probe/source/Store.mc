import Toybox.Application;
import Toybox.Lang;

// The real settings property and app storage, as the production app would
// use them.
class SdkStore {
    function getProperty() as String {
        var value = Application.Properties.getValue("transfer");
        return value instanceof String ? value : "";
    }

    function setProperty(value as String) as Void {
        Application.Properties.setValue("transfer", value);
    }

    function getRecord(key as String) as String {
        var value = Application.Storage.getValue(key);
        return value instanceof String ? value : "";
    }

    function setRecord(key as String, value as String) as Void {
        Application.Storage.setValue(key, value);
    }
}

// The parser cases run against fresh in-memory state, apart from SDK
// serialisation.
class MemoryStore {
    private var _property as String = "";
    private var _records as Dictionary = {};

    function initialize(property as String) {
        _property = property;
    }

    function getProperty() as String {
        return _property;
    }

    function setProperty(value as String) as Void {
        _property = value;
    }

    function getRecord(key as String) as String {
        var value = _records[key];
        return value instanceof String ? value : "";
    }

    function setRecord(key as String, value as String) as Void {
        _records[key] = value;
    }
}
